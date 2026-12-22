import Foundation
import SwiftData
import FirebaseAuth

/// TASK-422 Slice 2b / SCOPE_1.9.6 §4 ("Wait"): whether the phone is known to hold the rider's whole
/// Run/Walk history, so a new award can't be a false "longest" or "fastest". The twin of Android's
/// `HistoryCompleteness`.
///
/// Unknown is never complete. That's why a cloud count must come from a server read in this session
/// for the signed-in account: the persisted `cloudLifetimeRidesCount` can belong to an earlier
/// session or another account.
nonisolated enum HistoryCompleteness {
    /// - Parameters:
    ///   - serverCloudRideCount: the rider's cloud ride count from a server read in this session; nil until one succeeds.
    ///   - localCloudRideCount: local rides linked to a cloud document (`firestoreId != nil`).
    ///   - cloudPagingReachedEnd: cloud paging walked past the rider's last document in this session.
    static func isComplete(
        signedIn: Bool,
        serverCloudRideCount: Int?,
        localCloudRideCount: Int,
        cloudPagingReachedEnd: Bool = false
    ) -> Bool {
        // Signed out counts only when nothing here came from a cloud account: auth that hasn't
        // restored yet at launch must not open the gate on a partial history.
        guard signedIn else { return localCloudRideCount == 0 }
        // Everything the cloud would hand over is already here, even if its count disagrees
        // (a document the client can't read would otherwise hold the gate shut forever).
        if cloudPagingReachedEnd { return true }
        guard let serverCloudRideCount else { return false }
        return localCloudRideCount >= serverCloudRideCount
    }
}

/// TASK-422 Slice 2b: when stored awards are brought up to date, and which count as "earned". The
/// twin of Android's `AchievementSync`.
///
/// Nothing new is awarded until `historyComplete` says the phone holds the whole history; awards
/// already stored keep showing. `reconcile()` then recomputes everything silently (no reveal, no
/// telemetry), so records land on the activities that earned them. Only a ride saved while the
/// history is already complete reports `achievement_earned`, and only for that ride.
nonisolated struct AchievementSync {
    let recorder: AchievementRecorder
    /// `rx_achievements`. Off, nothing is written: fail closed.
    let achievementsOn: () -> Bool
    /// `rx_fastest_splits`.
    let fastestSplitsOn: () -> Bool
    let historyComplete: () -> Bool
    let earned: (AchievementType) -> Void
    /// TASK-440: asked under the recorder's lock; true while a ride is being finalized.
    var finalizing: AchievementFinalizingGate = .shared

    /// After a ride is saved. Telemetry covers `rideKey` alone, never what the replay moved elsewhere.
    @discardableResult
    func rideSaved(rideKey: String) -> AchievementRecorder.Outcome? {
        guard achievementsOn(), historyComplete() else { return nil }
        guard let outcome = recorder.refresh(fastestSplits: fastestSplitsOn()) else { return nil }
        outcome.newlyEarned[rideKey, default: []].forEach(earned)
        return outcome
    }

    /// At launch, when the history completes, and when a switch changes: a silent recompute.
    /// Nil when it stood aside for a ride being finalized; it runs again once that ride is done.
    @discardableResult
    func reconcile() -> AchievementRecorder.Outcome? {
        guard achievementsOn(), historyComplete() else { return nil }
        return recorder.refresh(fastestSplits: fastestSplitsOn(), skipIf: finalizing.reconcileShouldStandAside)
    }
}

/// TASK-440: rides being finalized, during which `AchievementSync.reconcile()` stands aside. The twin
/// of Android's `AchievementSync.finalizing`.
///
/// Without it, a flag, sign-in or cloud-count change between the save that writes a ride's end time
/// and `rideSaved` recomputed the new ride silently: its awards were stored before `rideSaved` ran,
/// so `achievement_earned` never fired. A skipped reconcile runs once the last finalizing ride is done.
nonisolated final class AchievementFinalizingGate: @unchecked Sendable {
    static let shared = AchievementFinalizingGate()

    private let lock = NSLock()
    private var rides = Set<String>()
    private var reconcileSkipped = false

    /// Before the ride's end time is saved, so no recompute can see it finished first.
    func begin(_ rideKey: String) {
        lock.withLock { _ = rides.insert(rideKey) }
    }

    /// After `rideSaved`, or when finalizing stops early. True when a skipped reconcile should run now.
    func end(_ rideKey: String) -> Bool {
        lock.withLock {
            rides.remove(rideKey)
            guard rides.isEmpty, reconcileSkipped else { return false }
            reconcileSkipped = false
            return true
        }
    }

    /// Asked by `reconcile()` under the recorder's lock.
    func reconcileShouldStandAside() -> Bool {
        lock.withLock {
            guard !rides.isEmpty else { return false }
            reconcileSkipped = true
            return true
        }
    }
}

/// TASK-422 Slice 2b: the app's inputs for `AchievementSync`, and when it runs.
@MainActor
enum AchievementSyncHost {
    private static var reconcileChain: Task<Void, Never>?
    private static var flagObserver: NSObjectProtocol?

    /// At launch: one silent recompute, then another whenever the flags change.
    static func start() {
        guard flagObserver == nil else { return }
        flagObserver = NotificationCenter.default.addObserver(
            forName: FeatureFlagsManager.didChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in AchievementSyncHost.reconcile() }
        }
        reconcile()
    }

    /// Inside the save that finished `rideKey`, in its own context, before the ride uploads, so the
    /// upload carries its awards.
    static func rideSaved(rideKey: String, context: ModelContext) {
        let inputs = Inputs.current()
        sync(context: context, inputs: inputs, earned: { TelemetryManager.shared.trackAchievementEarned(type: $0) })
            .rideSaved(rideKey: rideKey)
    }

    /// A silent recompute in a background context; runs are serialized.
    static func reconcile() {
        guard let container = DataRepository.shared.container else { return }
        let inputs = Inputs.current()
        // Fail closed without touching the store when the switch is off.
        guard inputs.achievements else { return }
        let previous = reconcileChain
        reconcileChain = Task.detached(priority: .utility) {
            await previous?.value
            let context = ModelContext(container)
            AchievementSyncHost.sync(context: context, inputs: inputs, earned: { _ in }).reconcile()
        }
    }

    /// Read on the main actor; the recorder itself may run anywhere.
    nonisolated struct Inputs: Sendable {
        var achievements: Bool
        var fastestSplits: Bool
        var signedIn: Bool
        var serverCloudRideCount: Int?

        @MainActor static func current() -> Inputs {
            let flags = FeatureFlagsManager.shared
            let uid = Auth.auth().currentUser?.uid
            let server = FirestoreSyncManager.shared.serverCloudRideCount
            return Inputs(
                achievements: flags.isEnabled(.rxAchievements),
                fastestSplits: flags.isEnabled(.rxFastestSplits),
                signedIn: uid != nil,
                serverCloudRideCount: (uid != nil && server?.uid == uid) ? server?.count : nil
            )
        }
    }

    nonisolated static func sync(context: ModelContext, inputs: Inputs, earned: @escaping (AchievementType) -> Void) -> AchievementSync {
        AchievementSync(
            recorder: AchievementRecorder(store: SwiftDataAchievementStore(context: context)),
            achievementsOn: { inputs.achievements },
            fastestSplitsOn: { inputs.fastestSplits },
            historyComplete: {
                HistoryCompleteness.isComplete(
                    signedIn: inputs.signedIn,
                    serverCloudRideCount: inputs.serverCloudRideCount,
                    localCloudRideCount: SwiftDataAchievementStore.cloudLinkedRideCount(context: context)
                )
            },
            earned: earned
        )
    }
}
