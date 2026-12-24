import Foundation

// TASK-468 (SCOPE_1.9.8 §14): Live ride's model, the twin of Android's `LiveRideModels` (#88), so
// a session started on one phone reads the same on the other. Wording lives with the strings
// (TASK-460); this only says which family of words an activity takes.

/// The host's activity, carried with the session as an enum (§14: "The activity travels with the
/// session as an enum").
nonisolated enum LiveRideActivity: String, CaseIterable, Sendable {
    case walk, run, cycle, bike, car

    /// §14: Walk → walking, "Join and walk"; Run → running; Cycle and Bike → riding, "Join and
    /// ride"; Car → driving, "Join and drive".
    enum WordingFamily: Sendable { case walk, run, ride, drive }

    var wordingFamily: WordingFamily {
        switch self {
        case .walk: return .walk
        case .run: return .run
        case .cycle, .bike: return .ride
        case .car: return .drive
        }
    }

    /// What `rawValue` goes on the wire as.
    var wireValue: String { rawValue }

    var persona: RidePersona {
        switch self {
        case .walk: return .walk
        case .run: return .run
        case .cycle: return .cycling
        case .bike: return .bikeDrive
        case .car: return .carDrive
        }
    }

    /// Auto rides as a cycle, as on Android.
    init(persona: RidePersona) {
        switch persona {
        case .walk: self = .walk
        case .run: self = .run
        case .cycling, .auto: self = .cycle
        case .bikeDrive: self = .bike
        case .carDrive: self = .car
        }
    }

    /// Reads what the backend or an older app sent. Anything unknown is a cycle, as on Android.
    init(wire raw: String?) {
        let clean = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if let exact = LiveRideActivity(rawValue: clean) { self = exact; return }
        switch clean {
        case "motorbike", "bike_drive", "ride": self = .bike
        case "car_drive", "drive": self = .car
        default: self = .cycle
        }
    }
}

/// Riders and watchers. Unknown is nil and hidden, never shown as a made-up zero.
nonisolated struct LiveRideCounts: Equatable, Sendable {
    var riders: Int?
    var watchers: Int?
}

nonisolated struct LiveRideMetadata: Equatable, Sendable {
    var activity: LiveRideActivity
    var counts: LiveRideCounts
}

// Telemetry values (§14 Telemetry, enums only), as on Android.

nonisolated enum LiveRideStartSource: String, Sendable {
    case startSheet = "start_sheet", rideScreen = "ride_screen", homeCard = "home_card"
}

nonisolated enum LiveRideLinkShareTarget: String, Sendable {
    case systemSheet = "system_sheet", copy, trustedWatchers = "trusted_watchers"
}

nonisolated enum LiveRideLeaveReason: String, Sendable {
    case riderStopped = "rider_stopped", hostEnded = "host_ended", expired, removed
}

nonisolated enum LiveRideOpenPlatform: String, Sendable {
    case app, web
}

nonisolated enum LiveRideLimits {
    /// A coupled live ride lasts at most this long, as on Android.
    static let maxCoupledDurationMinutes = 240

    /// Rider and watcher counts as buckets (§14: "Rider and watcher counts as buckets").
    static func countBucket(_ count: Int?) -> String {
        guard let count, count >= 0 else { return "unknown" }
        switch count {
        case 0: return "0"
        case 1: return "1"
        case 2...3: return "2_3"
        case 4...5: return "4_5"
        default: return "6_plus"
        }
    }
}
