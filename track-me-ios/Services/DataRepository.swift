import Foundation
import SwiftData

@MainActor
final class DataRepository {
    static let shared = DataRepository()
    private static let personaTitleMigrationKey = "ride_persona_title_migration_v1"
    var container: ModelContainer?

    // Location callbacks can arrive in batches. Keep their SwiftData work in
    // order so concurrent contexts cannot overwrite each other's relationship
    // updates, and so ride finalization can wait for the last point.
    private var pointWriteChain: Task<Void, Never>?

    func setup(container: ModelContainer) {
        self.container = container
        migrateGeneratedPersonaTitlesIfNeeded()
    }

    @discardableResult
    func saveRide(_ ride: Ride) -> Bool {
        guard let context = container?.mainContext else { return false }
        context.insert(ride)
        do {
            try context.save()
            return true
        } catch {
            context.rollback()
            NSLog("TrackMe: failed to persist ride start: %@", error.localizedDescription)
            return false
        }
    }

    func allRides() -> [Ride] {
        guard let ctx = container?.mainContext else { return [] }
        return (try? ctx.fetch(FetchDescriptor<Ride>())) ?? []
    }

    /// TASK-445: whether at least one completed non-sample local ride exists on this install.
    func hasCompletedRealRide() -> Bool {
        guard let ctx = container?.mainContext else { return false }
        var descriptor = FetchDescriptor<Ride>(
            predicate: #Predicate { !$0.isSample && !$0.pendingDelete && $0.endTime != nil }
        )
        descriptor.fetchLimit = 1
        return ((try? ctx.fetchCount(descriptor)) ?? 0) > 0
    }

    /// Every identifier that already represents a locally-present cloud ride:
    /// firestoreId (once set on upload) + id.uuidString (covers legacy rides whose
    /// doc id equals their UUID but whose firestoreId was never set).
    func existingCloudIds() -> Set<String> {
        var ids = Set<String>()
        for r in allRides() {
            if let f = r.firestoreId { ids.insert(f) }
            ids.insert(r.id.uuidString)
        }
        return ids
    }

    func importDownloadedRides(_ downloaded: [DownloadedRide], existingIds: Set<String>) {
        guard let ctx = container?.mainContext else { return }
        var inserted = 0
        for d in downloaded {
            // Dedup: skip if the firestoreId OR the (iOS-origin) uuid is already local.
            if existingIds.contains(d.firestoreId) || existingIds.contains(d.localId.uuidString) { continue }
            let ride = Ride(id: d.localId, startTime: d.startTime,
                            sourceInfo: d.sourceInfo, isSynced: true, title: d.title)
            ride.endTime = d.endTime
            ride.persona = d.persona
            ride.source = d.source
            if ride.ridePersona != .auto, RideTitleGenerator.isGeneratedTitle(ride.title) {
                ride.title = RideTitleGenerator.make(
                    startTime: ride.startTime,
                    persona: ride.ridePersona,
                    maxSpeedKmh: nil
                )
                ride.isSynced = false
            }
            ride.firestoreId = d.firestoreId
            ride.cloudChunkCount = d.chunkCount
            ride.startZoneId = d.startZoneId
            ride.trackingAlgorithmVersion = d.trackingAlgorithmVersion
            ride.revealKind = d.revealKind
            ride.revealPreviousBest = d.revealPreviousBest
            ride.revealMilestoneCount = d.revealMilestoneCount
            ride.isBroadcasted = d.isBroadcasted || (d.liveShareMode != nil)
            ride.liveShareMode = d.liveShareMode
            ride.liveShareIntervalsJson = d.liveShareIntervalsJson
            ride.earnedAchievementsJson = d.earnedAchievementsJson
            ctx.insert(ride)
            var importedPoints: [GPSPoint] = []
            for p in d.points {
                let point = GPSPoint(latitude: p.latitude, longitude: p.longitude,
                                     altitude: p.altitude, accuracy: p.accuracy,
                                     speed: p.speed, timestamp: p.timestamp, isPaused: p.isPaused,
                                     pauseOrigin: p.pauseOrigin,
                                     displayLatitude: p.displayLatitude,
                                     displayLongitude: p.displayLongitude)
                point.cumulativeDistanceMeters = p.cumulativeDistanceMeters
                point.ride = ride
                ctx.insert(point)
                importedPoints.append(point)
            }
            ride.applyAggregate(
                d.persistedAggregate
                    ?? d.aggregate(fallback: RideMetrics.reconstructed(from: importedPoints))
            )
            // TASK-246: the points went in moments ago and this context has not saved, so the
            // `points` relationship cannot be relied on to have materialised yet. Handing over the
            // points we just built is what stops a restored ride from landing without a shape --
            // which is exactly how Android's cloud rides ended up permanently generic.
            ride.refreshDashboardMetadata(freshPoints: importedPoints)
            inserted += 1
        }
        if inserted > 0 {
            try? ctx.save()
            HomeDashboardRepository.shared.invalidate()
        }
    }
    func savePointBackground(
        rideId: UUID,
        lat: Double,
        lng: Double,
        alt: Double,
        acc: Double,
        spd: Double,
        ts: Date,
        paused: Bool,
        pauseOrigin: String? = nil,
        displayLat: Double? = nil,
        displayLng: Double? = nil,
        checkpoint: RideAggregateSnapshot? = nil
    ) {
        guard let container = container else { return }

        let previousWrite = pointWriteChain
        pointWriteChain = Task { [weak self] in
            await previousWrite?.value
            guard self != nil else { return }

            let context = ModelContext(container)
            // Fetch the ride using its id in the serialized write context.
            let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
            do {
                guard let ride = try context.fetch(descriptor).first else { return }
                let point = GPSPoint(
                    latitude: lat,
                    longitude: lng,
                    altitude: alt,
                    accuracy: acc,
                    speed: spd,
                    timestamp: ts,
                    isPaused: paused,
                    pauseOrigin: paused ? PauseOriginWire.normalize(pauseOrigin) : nil,
                    displayLatitude: displayLat,
                    displayLongitude: displayLng
                )
                point.ride = ride
                context.insert(point)
                // Point and totals commit together. Recovery never reconstructs V2 step distance
                // from a coordinate chord, nor replays a point already represented in the totals.
                if let checkpoint, ride.trackingAlgorithmVersion == 2 {
                    ride.applyAggregate(checkpoint)
                    point.cumulativeDistanceMeters = checkpoint.distanceMeters
                }
                try context.save()
            } catch {
                if Self.isOutOfSpace(error) {
                    // Disk filled mid-write — park the ride instead of losing points silently.
                    TrackingManager.shared.enterStorageLowState()
                } else {
                    NSLog("TrackMe: failed to persist GPS point: %@", error.localizedDescription)
                }
            }
        }
    }

    func flushPendingPointWrites() async {
        await pointWriteChain?.value
    }

    /// Detects out-of-space failures (Cocoa `NSFileWriteOutOfSpaceError` or
    /// SQLite `SQLITE_FULL`), including when SwiftData wraps the underlying error.
    static func isOutOfSpace(_ error: Error) -> Bool {
        func matches(_ e: NSError) -> Bool {
            (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError)
                || (e.domain == "NSSQLiteErrorDomain" && e.code == 13) // SQLITE_FULL
        }
        let ns = error as NSError
        if matches(ns) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, matches(underlying) { return true }
        return false
    }

    func finishRide(
        rideId: UUID,
        endedAt: Date,
        aggregate: RideAggregateSnapshot,
        liveShareIntervals: [LiveShareInterval] = []
    ) {
        guard let container = container else { return }

        let pendingWrites = pointWriteChain
        pointWriteChain = Task { [weak self] in
            await pendingWrites?.value
            guard self != nil else { return }

            // TASK-440: achievement reconciles stand aside from here until `rideSaved` has run, so a
            // flag or sign-in change meanwhile can't store this ride's awards silently.
            let rideKey = rideId.uuidString
            AchievementFinalizingGate.shared.begin(rideKey)
            defer {
                if AchievementFinalizingGate.shared.end(rideKey) { AchievementSyncHost.reconcile() }
            }

            let context = ModelContext(container)
            let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
            do {
                guard let ride = try context.fetch(descriptor).first else { return }
                let resolvedEnd = max(endedAt, ride.startTime)
                ride.endTime = resolvedEnd
                ride.applyAggregate(aggregate)
                let startMs = Int64((ride.startTime.timeIntervalSince1970 * 1_000.0).rounded())
                let endMs = Int64((resolvedEnd.timeIntervalSince1970 * 1_000.0).rounded())
                let clippedIntervals = LiveShareIntervals.normalize(
                    liveShareIntervals,
                    minStartMillis: startMs,
                    maxEndMillis: endMs
                )
                if !clippedIntervals.isEmpty {
                    ride.isBroadcasted = true
                    ride.liveShareIntervalsJson = LiveShareIntervals.serialize(clippedIntervals)
                    ride.liveShareMode = LiveShareIntervals.resolveMode(
                        rideStartMillis: startMs,
                        rideEndMillis: endMs,
                        intervals: clippedIntervals
                    )
                }
                ride.refreshDashboardMetadata()

                // TASK-232: the largest roster seen while this ride was recording is what a rider
                // means by "how many of us rode". Only ever grows, and only for a ride already
                // marked as a group ride — joining a group after a solo ride does not
                // retroactively make it one.
                let groupAtEnd = await GroupRideManager.shared.state
                if ride.wasGroupRide, groupAtEnd.isActive {
                    let observed = max(ride.groupRiderCount ?? 0, groupAtEnd.memberCount)
                    ride.groupRiderCount = observed > 0 ? observed : nil
                }

                if RideTitleGenerator.isGeneratedTitle(ride.title) {
                    ride.title = RideTitleGenerator.make(
                        startTime: ride.startTime,
                        persona: ride.ridePersona,
                        maxSpeedKmh: aggregate.maxSpeedMps * 3.6
                    )
                }

                try context.save()
                HomeDashboardRepository.shared.invalidate()

                // TASK-422 Slice 2b: awards before the upload, so the ride carries them. A failure
                // here never costs the ride: the recorder only writes its one field.
                AchievementSyncHost.rideSaved(rideKey: ride.id.uuidString, context: context)

                // Fire and forget cloud sync
                FirestoreSyncManager.shared.syncRide(ride)
            } catch {
                if Self.isOutOfSpace(error) {
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Couldn't save ride — free up storage and try again."),
                        style: .error
                    )
                }
                NSLog("TrackMe: failed to finalize ride: %@", error.localizedDescription)
            }
        }
    }

    /// Removes a ride that was explicitly abandoned during the near-empty start window.
    /// Serialized behind point writes so an in-flight location callback cannot resurrect it.
    /// SCOPE_1.8.9 §13 — what the ride earned, written once at save. Queued behind the ride's own
    /// writes like `finishRide`, so it lands on the finished row instead of racing it. A ride already
    /// uploaded is marked for another pass, so the reveal reaches the cloud rather than stranding here.
    func recordEarnedReveal(rideId: UUID, kind: RevealKind, previousBest: Double?, milestoneCount: Int?) {
        guard let container = container else { return }
        let pendingWrites = pointWriteChain
        pointWriteChain = Task { [weak self] in
            await pendingWrites?.value
            guard self != nil else { return }
            let context = ModelContext(container)
            let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
            do {
                guard let ride = try context.fetch(descriptor).first else { return }
                ride.revealKind = kind.wireName
                ride.revealPreviousBest = previousBest
                ride.revealMilestoneCount = milestoneCount
                if ride.isSynced { ride.isSynced = false }
                try context.save()
            } catch {
                NSLog("TrackMe: failed to record earned reveal: %@", error.localizedDescription)
            }
        }
    }

    /// SCOPE_1.8.9 §7 — caches the place names for the trimmed route's ends. Local only.
    func setPlaceLabels(rideId: UUID, start: String?, end: String?) {
        guard let context = container?.mainContext else { return }
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
        guard let ride = try? context.fetch(descriptor).first else { return }
        ride.placeLabelStart = start
        ride.placeLabelEnd = end
        do {
            try context.save()
        } catch {
            context.rollback()
            NSLog("TrackMe: failed to cache place labels: %@", error.localizedDescription)
        }
    }

    /**
     * TASK-369: Prunes trailing dwell points recorded while stationary indoors after auto-ending.
     * Keeps distance, pace, and route splits truthful to actual transit.
     */
    func deletePointsAfter(rideId: UUID, timestamp: Date) {
        guard let container = container else { return }

        let pendingWrites = pointWriteChain
        pointWriteChain = Task { [weak self] in
            await pendingWrites?.value
            guard self != nil else { return }

            let context = ModelContext(container)
            let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
            do {
                guard let ride = try context.fetch(descriptor).first else { return }
                if let points = ride.points {
                    for point in points where point.timestamp > timestamp {
                        context.delete(point)
                    }
                    try context.save()
                }
            } catch {
                NSLog("TrackMe: failed to prune trailing dwell points: %@", error.localizedDescription)
            }
        }
    }

    func deleteRide(rideId: UUID) {
        guard let container = container else { return }

        let pendingWrites = pointWriteChain
        pointWriteChain = Task { [weak self] in
            await pendingWrites?.value
            guard self != nil else { return }

            let context = ModelContext(container)
            let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
            do {
                guard let ride = try context.fetch(descriptor).first else { return }
                // TASK-443: also drains queued cloud deletes, which can be long rides.
                RideRemoval.hide(ride)
                try context.save()
                HomeDashboardRepository.shared.invalidate()
                RideRemoval.schedulePurge()
            } catch {
                NSLog("TrackMe: failed to discard near-empty ride: %@", error.localizedDescription)
            }
        }
    }

    /// Marks a ride before any remote delete is attempted. The flag survives a
    /// process death and blocks upload, closing the resurrection window described
    /// in scope 1.7.3 §2 (pendingDelete → cloud batch → local delete).
    func markRidePendingDelete(rideId: UUID) -> Bool {
        guard let context = container?.mainContext else { return false }
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
        guard let ride = try? context.fetch(descriptor).first else { return false }
        ride.pendingDelete = true
        // TASK-443: `pendingDelete` only turns stats off. `refreshDashboardMetadata()` would also
        // re-read every point for the route shape: seconds on the main thread for a long ride.
        ride.qualifiesForStats = false
        do {
            try context.save()
            HomeDashboardRepository.shared.invalidate()
            return true
        } catch {
            context.rollback()
            NSLog("TrackMe: failed to mark ride pending delete: %@", error.localizedDescription)
            return false
        }
    }

    func restorePendingDelete(rideId: UUID) {
        guard let context = container?.mainContext else { return }
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
        // A ride the rider already deleted locally stays deleted (TASK-443).
        guard let ride = try? context.fetch(descriptor).first, !ride.purgePending else { return }
        ride.pendingDelete = false
        ride.refreshDashboardMetadata()
        do {
            try context.save()
            HomeDashboardRepository.shared.invalidate()
        } catch {
            context.rollback()
            NSLog("TrackMe: failed to restore ride after rejected delete: %@", error.localizedDescription)
        }
    }

    func pendingDeleteRides() -> [Ride] {
        // TASK-443: a hidden ride's cloud copy is already gone; only its local purge remains.
        allRides().filter { $0.pendingDelete && !$0.purgePending }
    }

    /// Corrects titles created before persona-aware naming landed. Only known
    /// generated titles are changed; a title edited by the user is never touched.
    private func migrateGeneratedPersonaTitlesIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.personaTitleMigrationKey),
              let context = container?.mainContext else { return }

        let rides = (try? context.fetch(FetchDescriptor<Ride>())) ?? []
        var changed = false
        for ride in rides where ride.ridePersona != .auto && RideTitleGenerator.isGeneratedTitle(ride.title) {
            ride.title = RideTitleGenerator.make(
                startTime: ride.startTime,
                persona: ride.ridePersona,
                points: ride.points ?? []
            )
            ride.isSynced = false
            changed = true
        }

        do {
            if changed { try context.save() }
            defaults.set(true, forKey: Self.personaTitleMigrationKey)
        } catch {
            NSLog("TrackMe: failed to migrate generated persona titles: %@", error.localizedDescription)
        }
    }

    /// Deletes ALL locally-stored rides and GPS points.
    /// Serialized behind any pending point writes so a concurrent background insert can't resurrect a row after the wipe.
    /// Throws if the SwiftData delete/save fails (caller must NOT report success on throw).
    func wipeAllLocalData() async throws {
        guard let container = container else { return }

        // Drain any in-flight point writes first (same pattern as finishRide).
        let pending = pointWriteChain
        await pending?.value

        let context = ModelContext(container)
        // Delete points before rides to avoid dangling relationships regardless of the
        // container's delete rule. Bulk model-delete is available on this deployment target.
        try context.delete(model: GPSPoint.self)
        try context.delete(model: RideGroupLeg.self)
        try context.delete(model: RideGroup.self)
        try context.delete(model: Ride.self)
        try context.save()
        HomeDashboardRepository.shared.resetAfterWipe()
    }

}
