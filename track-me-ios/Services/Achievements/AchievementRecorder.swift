import Foundation

/// TASK-422: the rides as `AchievementRecorder` reads and writes them.
nonisolated protocol AchievementStore {
    /// Every Run and Walk on the device, including ones waiting to be deleted.
    func runsAndWalks() -> [AchievementRecorder.StoredRide]
    /// The ride's points for timing, oldest first. Only read while `rx_fastest_splits` is on.
    func effortSamples(rideKey: String) -> [EffortSample]
    /// A direct write of the one field.
    func saveEarned(rideKey: String, json: String?)
}

/// TASK-422: keeps every Run and Walk's `earnedAchievementsJson` in step with the history that exists
/// now. The twin of Android's `AchievementRecorder`.
///
/// Each refresh replays the whole history through `AchievementLedger`, so a new activity, a trim, a
/// delete, a restore or an undo all end with the same answer a fresh install would reach. Callers
/// must not refresh part-way through a cloud restore: `AchievementLedger.derive` needs the complete
/// history, or records go to whichever rides had arrived.
///
/// Writes are local. Nothing here marks a ride for upload: the stored value is a cache of a replay any
/// device can repeat, and beating a record changes the older ride's current-record marker, which must
/// not re-upload that ride. The ride being saved is uploaded by its own save path, so it carries its
/// awards when the refresh runs before that upload.
///
/// Nonisolated so it can run in a background `ModelContext`: it reads every eligible ride's points.
nonisolated struct AchievementRecorder {

    /// One stored Run or Walk, as its row reads now. Efforts are timed here, not by the store.
    struct StoredRide: Equatable {
        var facts: AchievementRide
        var earnedJson: String?
        var rideKey: String { facts.rideKey }
    }

    struct Outcome: Equatable {
        /// Rides whose stored value changed, in the order the store listed them.
        var written: [String]
        /// Types each ride holds now that it did not hold before. Telemetry fires for the saved ride only.
        var newlyEarned: [String: [AchievementType]]
    }

    let store: any AchievementStore

    /// TASK-440: one refresh at a time across every context. `rideSaved` runs in the save's context
    /// and `reconcile` in a background one; unserialized, a reconcile that read the history before a
    /// save could write stale record markers over the ones the save just wrote. The twin of
    /// Android's recorder `Mutex`.
    private static let refreshLock = NSLock()

    /// `fastestSplits` is `rx_fastest_splits`. Off, efforts are not timed and stored fastest awards stay as they are.
    ///
    /// `skipIf` is asked under the lock, after the history is read, and a true answer ends the run
    /// with nothing written (nil). TASK-440: that's how a silent recompute stands aside for a ride
    /// that is still being finalized.
    func refresh(fastestSplits: Bool, skipIf: () -> Bool = { false }) -> Outcome? {
        Self.refreshLock.withLock { refreshLocked(fastestSplits: fastestSplits, skipIf: skipIf) }
    }

    private func refreshLocked(fastestSplits: Bool, skipIf: () -> Bool) -> Outcome? {
        let stored = store.runsAndWalks()
        if skipIf() { return nil }
        let rides = stored.map { ride -> AchievementRide in
            guard fastestSplits, ride.facts.isEligible else { return ride.facts }
            let samples = store.effortSamples(rideKey: ride.rideKey)
            var timed = ride.facts
            timed.fastest1KMillis = FastestEffort.fastestMillis(samples, targetMeters: 1_000, persona: timed.persona)
            timed.fastest5KMillis = FastestEffort.fastestMillis(samples, targetMeters: 5_000, persona: timed.persona)
            return timed
        }
        let book = AchievementLedger.derive(rides, fastestSplits: fastestSplits)

        var outcome = Outcome(written: [], newlyEarned: [:])
        for ride in stored {
            let next = book.storedJson(for: ride.rideKey, existingJson: ride.earnedJson)
            guard next != ride.earnedJson else { continue }
            let before = Set(AchievementCodec.decode(ride.earnedJson).map(\.type))
            let gained = AchievementCodec.decode(next).map(\.type).filter { !before.contains($0) }
            store.saveEarned(rideKey: ride.rideKey, json: next)
            outcome.written.append(ride.rideKey)
            if !gained.isEmpty { outcome.newlyEarned[ride.rideKey] = gained }
        }
        return outcome
    }
}
