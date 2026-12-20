import Foundation

/// TASK-422: what a single Run or Walk can earn. The twin of Android's `AchievementType`.
///
/// The raw value is the persisted value, the `achievement_earned {type}` telemetry value and
/// Android's value, so it must never be renamed. Case order is presentation order: the first one an
/// activity earned leads its panel and is the default for its share card. The order is Product's
/// decision (SCOPE_1.9.6 §4): first 10 km, first 5 km, fastest 5 km, fastest 1 km, longest distance,
/// longest moving time.
///
/// These are deliberately not `RevealKind` values. `revealMilestoneCount` means total ride count, and
/// a 5 km milestone stored there would be read by shipped clients as "your 5th ride".
nonisolated enum AchievementType: String, CaseIterable, Sendable {
    case first10K = "first_10k"
    case first5K = "first_5k"
    case fastest5K = "fastest_5k"
    case fastest1K = "fastest_1k"
    case longestDistance = "longest_distance"
    case longestMovingTime = "longest_moving_time"

    /// A record can be beaten later; a first 5 km or 10 km cannot.
    var isRecord: Bool { self != .first5K && self != .first10K }

    private var isFastestEffort: Bool { self == .fastest5K || self == .fastest1K }

    /// The types that may be earned, rewritten and shown while `rx_fastest_splits` is in this
    /// position. A type left out was **not looked at**, which is not the same as not earned: its
    /// stored awards stay exactly as they are until the switch is on again.
    static func evaluated(fastestSplits: Bool) -> Set<AchievementType> {
        Set(allCases.filter { fastestSplits || !$0.isFastestEffort })
    }

    var presentationOrder: Int { Self.allCases.firstIndex(of: self) ?? Self.allCases.count }

    /// Strict, so a tie leaves the record with whoever set it first.
    func beats(_ candidate: Double, _ record: Double) -> Bool {
        switch self {
        case .fastest1K, .fastest5K: return candidate < record
        default: return candidate > record
        }
    }
}

/// The stored facts of one activity. Distances are final, unrounded metres: a ride shown as "5.0 km"
/// that measured 4,996 m has not reached 5 km.
///
/// The caller supplies joined activities as their original legs, so nothing is counted twice. It may
/// skip timing the fastest efforts while `rx_fastest_splits` is off; they are ignored then.
nonisolated struct AchievementRide: Equatable, Sendable {
    /// Unique among the rides passed together. Only decides order when two rides start together.
    var rideKey: String
    var startedAtEpochMillis: Int64
    var persona: RidePersona
    var source: String
    var distanceMeters: Double
    var movingMillis: Int64?
    var qualifiesForStats = true
    var isSample = false
    var pendingDelete = false
    var fastest1KMillis: Int64?
    var fastest5KMillis: Int64?

    var isEligible: Bool {
        (persona == .run || persona == .walk)
            && RideSource.earnsProgress(source) && qualifiesForStats && !isSample && !pendingDelete
    }

    /// The figure `type` compares: metres or milliseconds. Nil when the ride has no usable one.
    func figure(for type: AchievementType) -> Double? {
        let figure: Double?
        switch type {
        case .first5K: figure = distanceMeters >= 5_000 ? distanceMeters : nil
        case .first10K: figure = distanceMeters >= 10_000 ? distanceMeters : nil
        case .longestDistance: figure = distanceMeters
        case .longestMovingTime: figure = movingMillis.map(Double.init)
        case .fastest1K: figure = fastest1KMillis.map(Double.init)
        case .fastest5K: figure = fastest5KMillis.map(Double.init)
        }
        guard let figure, figure.isFinite, figure > 0 else { return nil }
        return figure
    }
}

/// One outcome with the evidence for it, as it stood when the activity earned it.
nonisolated struct EarnedAchievement: Equatable, Sendable {
    var type: AchievementType
    var persona: RidePersona
    /// Metres for distance types, milliseconds for time types.
    var value: Double
    /// The record this beat, in the same unit. Nil for a first 5 km or 10 km.
    var previousBest: Double?
    var earnedAtEpochMillis: Int64
    /// Whether it still stands. Recomputed; always false for a first 5 km or 10 km.
    var isCurrentRecord = false

    /// Whether the ride **as stored now** still supports this claim. A trim can shorten a ride after
    /// the award was saved, and no surface may show a claim the ride no longer backs. This is the
    /// same discipline `AwardEligibility` applies to the legacy reveal.
    func holds(for ride: AchievementRide) -> Bool {
        guard ride.isEligible, ride.persona == persona, let figure = ride.figure(for: type) else { return false }
        guard type.isRecord else { return true }
        guard let previousBest else { return false }
        return type.beats(figure, previousBest)
    }
}
