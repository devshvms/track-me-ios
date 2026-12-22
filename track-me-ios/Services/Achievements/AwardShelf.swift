import Foundation

/// TASK-422: the awards one activity shows, on Ride Details and as its share-card badges. The twin of
/// Android's `AwardShelf`.
///
/// Only claims the ride **as stored now** still supports, so a trim that took a run under 5 km also
/// takes its "first 5 km" away. Only types whose switch is on: with `rx_achievements` off nothing
/// shows, and with `rx_fastest_splits` off the fastest efforts are hidden but stay stored. In
/// presentation order, so the first is the lead on Ride Details and the card's default.
///
/// `EarnedAchievement.isCurrentRecord` tells "earned on this date" apart from "still the record".
nonisolated enum AwardShelf {

    static func shown(
        earnedJson: String?,
        ride: AchievementRide,
        achievements: Bool,
        fastestSplits: Bool
    ) -> [EarnedAchievement] {
        guard achievements else { return [] }
        let visible = AchievementType.evaluated(fastestSplits: fastestSplits)
        return AchievementCodec.decode(earnedJson)
            .filter { visible.contains($0.type) && $0.holds(for: ride) }
            .sorted { $0.type.presentationOrder < $1.type.presentationOrder }
    }

    /// Whether `earnedJson` holds a fastest effort, which needs the ride's points to be re-checked.
    static func needsTiming(_ earnedJson: String?) -> Bool {
        AchievementCodec.decode(earnedJson).contains { $0.type == .fastest1K || $0.type == .fastest5K }
    }

    /// `ride` with its fastest efforts timed from `samples`, which a fastest claim needs before
    /// `EarnedAchievement.holds(for:)` can re-check it. Untouched while `rx_fastest_splits` is off.
    static func timed(_ ride: AchievementRide, samples: [EffortSample], fastestSplits: Bool) -> AchievementRide {
        guard fastestSplits else { return ride }
        var timed = ride
        timed.fastest1KMillis = FastestEffort.fastestMillis(samples, targetMeters: 1_000, persona: ride.persona)
        timed.fastest5KMillis = FastestEffort.fastestMillis(samples, targetMeters: 5_000, persona: ride.persona)
        return timed
    }
}
