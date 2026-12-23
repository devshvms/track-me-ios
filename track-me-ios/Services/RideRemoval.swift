import Foundation
import SwiftData

/// TASK-443 (SCOPE_1.9.7 A1): deleting a ride without freezing the app.
///
/// `context.delete(ride)` cascades to every `GPSPoint`, and SwiftData works the cascade out at
/// `save()` one point at a time: an 8 h ride (28,801 points) held the main thread for 421 s on the
/// 1.9.6 Release build. So a delete is two steps:
///
/// 1. **Hide** (`hide`): flag the ride `purgePending` and `pendingDelete`. One row changes, so the
///    caller's `save()` is instant, and every list, total and sync path stops seeing the ride.
/// 2. **Purge** (`purge`): in a fresh context, batch-delete the ride's points and then the ride
///    by predicate. Store-level deletes, no per-point cascade. Runs shortly after a hide and at
///    every launch, so a delete interrupted by the app being killed finishes next time.
///
/// Never `delete(ride)` on an instance after its points were batch-deleted: SwiftData invalidates
/// the in-memory points and crashes at save. The purge touches no instance a screen could hold.
@MainActor
enum RideRemoval {
    /// Hides `ride` everywhere. The caller saves; nothing is lost if it doesn't.
    static func hide(_ ride: Ride) {
        ride.purgePending = true
        ride.pendingDelete = true
        // All `refreshDashboardMetadata()` would change: `pendingDelete` makes it false. It also
        // re-reads every point for the route shape, which is seconds on a long ride.
        ride.qualifiesForStats = false
    }

    /// Purges hidden rides a moment after a delete, once the deleting screen has let go of them.
    static func schedulePurge(after delay: Duration = .seconds(2)) {
        guard let container = DataRepository.shared.container else { return }
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            purgeQuietly(container: container)
        }
    }

    static func purgeQuietly(container: ModelContainer) {
        do {
            let purged = try purge(container: container)
            if purged > 0 { HomeDashboardRepository.shared.invalidate() }
        } catch {
            NSLog("TrackMe: ride purge failed; retried next launch: %@", error.localizedDescription)
        }
    }

    /// Deletes every hidden ride and its points. Returns how many rides went.
    @discardableResult
    static func purge(container: ModelContainer) throws -> Int {
        let context = ModelContext(container)
        context.autosaveEnabled = false
        let ids = try context.fetch(FetchDescriptor<Ride>(predicate: #Predicate { $0.purgePending })).map(\.id)
        for id in ids {
            // Points first: if the app dies between the two saves, the ride is still hidden and the
            // next purge removes it. A half-deleted ride never shows.
            try context.delete(model: GPSPoint.self, where: #Predicate { $0.ride?.id == id })
            try context.save()
            try context.delete(model: Ride.self, where: #Predicate { $0.id == id && $0.purgePending })
            try context.save()
        }
        return ids.count
    }
}
