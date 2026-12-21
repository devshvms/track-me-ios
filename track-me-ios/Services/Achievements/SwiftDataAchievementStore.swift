import Foundation
import SwiftData

/// TASK-422: the SwiftData rides as `AchievementRecorder` reads and writes them. The twin of
/// Android's `RoomAchievementStore`.
nonisolated final class SwiftDataAchievementStore: AchievementStore {
    private let context: ModelContext
    private var ridesByKey: [String: Ride] = [:]

    init(context: ModelContext) {
        self.context = context
    }

    /// Finished rides only: a ride still recording has no final figures to compare.
    func runsAndWalks() -> [AchievementRecorder.StoredRide] {
        let run = RidePersona.run.rawValue
        let walk = RidePersona.walk.rawValue
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.persona == run || $0.persona == walk })
        let rides = ((try? context.fetch(descriptor)) ?? []).filter(Self.isFinishedRide)
        ridesByKey = Dictionary(rides.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        return rides.map { AchievementRecorder.StoredRide(facts: Self.facts(for: $0), earnedJson: $0.earnedAchievementsJson) }
    }

    func effortSamples(rideKey: String) -> [EffortSample] {
        guard let ride = ridesByKey[rideKey] else { return [] }
        return (ride.points ?? []).sorted { $0.timestamp < $1.timestamp }.map(Self.sample)
    }

    func saveEarned(rideKey: String, json: String?) {
        guard let ride = ridesByKey[rideKey] else { return }
        ride.earnedAchievementsJson = json
        try? context.save()
    }

    static func isFinishedRide(_ ride: Ride) -> Bool {
        ride.endTime != nil
    }

    /// TASK-422 Slice 2b: local rides linked to a cloud document, for `HistoryCompleteness`.
    static func cloudLinkedRideCount(context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.firestoreId != nil })
        return (try? context.fetchCount(descriptor)) ?? 0
    }

    /// The stored facts the ledger compares: the same figures The Award re-checks
    /// (`ExportTemplateBuilder`), so a claim never rests on a figure the ride no longer shows.
    static func facts(for ride: Ride) -> AchievementRide {
        let aggregate = ride.aggregateSnapshot
        var facts = AchievementRide(
            rideKey: ride.id.uuidString,
            startedAtEpochMillis: Int64((ride.startTime.timeIntervalSince1970 * 1_000).rounded()),
            persona: RidePersona(rawValue: ride.persona) ?? .auto,
            source: ride.source,
            distanceMeters: aggregate.distanceMeters,
            movingMillis: aggregate.movingDurationMillis
        )
        facts.qualifiesForStats = ride.qualifiesForStats
        facts.isSample = ride.isSample
        facts.pendingDelete = ride.pendingDelete
        return facts
    }

    /// Any pause marker ends a timed stretch: time across it was not observed.
    static func sample(_ point: GPSPoint) -> EffortSample {
        EffortSample(
            timestampMillis: Int64((point.timestamp.timeIntervalSince1970 * 1_000).rounded()),
            cumulativeDistanceMeters: point.cumulativeDistanceMeters,
            isPauseBoundary: point.isPaused || point.pauseOrigin != nil
        )
    }
}

extension SwiftDataAchievementStore {
    /// TASK-422: My Progress → Run / Walk, and the rides its rows open. Points are read only for
    /// rides that hold a fastest award, and only while `rx_fastest_splits` is on.
    func runWalkRecords(achievements: Bool, fastestSplits: Bool) -> (sections: [RunWalkRecords.Section], rides: [String: Ride]) {
        guard achievements else { return ([], [:]) }
        let stored = runsAndWalks().filter { $0.earnedJson != nil }
        let rides = stored.map { ride -> RunWalkRecords.Ride in
            let timing = fastestSplits && AwardShelf.needsTiming(ride.earnedJson)
            let facts = AwardShelf.timed(ride.facts, samples: timing ? effortSamples(rideKey: ride.rideKey) : [], fastestSplits: timing)
            return RunWalkRecords.Ride(facts: facts, earnedJson: ride.earnedJson)
        }
        return (RunWalkRecords.sections(rides, achievements: achievements, fastestSplits: fastestSplits), ridesByKey)
    }
}

