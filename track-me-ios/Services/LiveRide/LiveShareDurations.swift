import Foundation

/// Share duration choices (shvm, 29 Dec 18:04: "share until ride stops", the default).
///
/// A share tied to a ride already stops when the ride ends. "Until ride stops" sets no shorter
/// limit: it asks for the server's own maximum, which stays the backstop (240 min for a paired
/// Live ride, 1440 min for a plain share). The server refuses a Live ride above 240, so this
/// never asks for more. Mirrors Android `LiveShareDurations`.
nonisolated enum LiveShareDurations {
    static let liveRideUntilRideStopsMinutes = LiveRideStrings.maxCoupledDurationMinutes
    static let plainShareUntilRideStopsMinutes = 1440
    static let plainShareUnlinkedDefaultMinutes = 30

    /// Live ride sheet: Until ride stops (default), 30 min, 1 hr, 2 hr.
    static let liveRideOptions: [Int] = [liveRideUntilRideStopsMinutes, 30, 60, 120]
    static let liveRideDefaultMinutes = liveRideUntilRideStopsMinutes

    /// Plain share tied to a ride: Until ride stops (default), 30 min, 1 hr, 2 hr. Not tied: as before.
    static func plainShareOptions(stopsWithRide: Bool) -> [Int] {
        stopsWithRide ? [plainShareUntilRideStopsMinutes, 30, 60, 120] : [30, 60, 120, 1440]
    }

    static func plainShareDefaultMinutes(stopsWithRide: Bool) -> Int {
        stopsWithRide ? plainShareUntilRideStopsMinutes : plainShareUnlinkedDefaultMinutes
    }

    static func isLiveRideUntilRideStops(_ minutes: Int) -> Bool {
        minutes == liveRideUntilRideStopsMinutes
    }

    static func isPlainShareUntilRideStops(_ minutes: Int, stopsWithRide: Bool) -> Bool {
        stopsWithRide && minutes == plainShareUntilRideStopsMinutes
    }
}
