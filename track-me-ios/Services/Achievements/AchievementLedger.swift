import Foundation

/// The activity that holds a record, or that first completed a distance.
nonisolated struct AchievementHolder: Equatable, Sendable {
    let type: AchievementType
    let persona: RidePersona
    let rideKey: String
    let value: Double
    let achievedAtEpochMillis: Int64
}

nonisolated struct AchievementBook: Equatable, Sendable {
    /// Only rides that earned something, each in presentation order.
    let earnedByRide: [String: [EarnedAchievement]]
    /// For My Progress. Includes a baseline nobody has beaten yet, which earns no award.
    let currentHolders: [AchievementHolder]
}

/// TASK-422: replays a rider's Run and Walk history in order and works out what each activity earned.
/// The twin of Android's `AchievementLedger`; both run the same `achievements-v1.json` vectors.
///
/// Recomputing from the whole history, rather than comparing against a running best, is what makes
/// trim, delete, restore and undo correct: the answer always matches the rides that exist. It also
/// means **`derive` must be given the complete history**. Called part-way through a restore it would
/// hand out records to whichever rides had arrived.
///
/// Run and Walk never compete with each other. The first activity with a usable figure sets the
/// baseline and earns no record, because it beat nothing.
nonisolated enum AchievementLedger {

    private struct Slot: Hashable {
        let persona: RidePersona
        let type: AchievementType
    }

    static func derive(_ rides: [AchievementRide]) -> AchievementBook {
        var holders: [Slot: AchievementHolder] = [:]
        var earned: [String: [EarnedAchievement]] = [:]
        var seen = Set<String>()

        let ordered = rides
            .filter { $0.isEligible && seen.insert($0.rideKey).inserted }
            .sorted { ($0.startedAtEpochMillis, $0.rideKey) < ($1.startedAtEpochMillis, $1.rideKey) }
        for ride in ordered {
            let awards = AchievementType.allCases.compactMap { fold(ride, $0, &holders) }
            if !awards.isEmpty { earned[ride.rideKey] = awards }
        }

        return AchievementBook(
            earnedByRide: Dictionary(uniqueKeysWithValues: earned.map { rideKey, awards in
                (rideKey, awards.map { award in
                    var award = award
                    let holder = holders[Slot(persona: award.persona, type: award.type)]
                    award.isCurrentRecord = award.type.isRecord && holder?.rideKey == rideKey
                    return award
                })
            }),
            currentHolders: RidePersona.allCases.flatMap { persona in
                AchievementType.allCases.compactMap { holders[Slot(persona: persona, type: $0)] }
            }
        )
    }

    private static func fold(
        _ ride: AchievementRide,
        _ type: AchievementType,
        _ holders: inout [Slot: AchievementHolder]
    ) -> EarnedAchievement? {
        guard let figure = ride.figure(for: type) else { return nil }
        let slot = Slot(persona: ride.persona, type: type)
        let holder = holders[slot]
        if let holder, !(type.isRecord && type.beats(figure, holder.value)) { return nil }

        holders[slot] = AchievementHolder(
            type: type, persona: ride.persona, rideKey: ride.rideKey,
            value: figure, achievedAtEpochMillis: ride.startedAtEpochMillis
        )
        if holder == nil && type.isRecord { return nil }
        return EarnedAchievement(
            type: type, persona: ride.persona, value: figure,
            previousBest: holder?.value, earnedAtEpochMillis: ride.startedAtEpochMillis
        )
    }
}
