import Foundation

/// TASK-443: a ride's points for Ride Details, sorted and trimmed once per screen.
///
/// `RideDetailView` read its points through computed properties about twenty times per body
/// evaluation, and each read sorted every point (twice, through `trim`). An 8 h ride (about
/// 29,000 points) never finished opening on a Release build, and on a 1 h ride the delete
/// confirmation took ~10 s to appear and the screen ~15 s to respond after Delete.
///
/// A reference type so the view can fill it lazily while its body is evaluated, without that
/// counting as a state change. It is keyed on the ride and its stored `pointCount`, which is
/// updated whenever its points are, and an empty result is never kept, so a ride whose points
/// arrive after the screen opened is still drawn.
@MainActor
final class RideDetailPointCache {
    private struct Key: Equatable {
        let rideID: UUID
        let pointCount: Int?
    }

    private var key: Key?
    private var cachedAll: [GPSPoint] = []
    private var cachedTrimmed: [GPSPoint] = []
    private var cachedTrim = RideTrimmer.window(for: [])

    /// Everything the device recorded, in order.
    func all(for ride: Ride) -> [GPSPoint] {
        load(ride)
        return cachedAll
    }

    /// The stationary head and tail a rider did not mean to record (TASK-253).
    func trim(for ride: Ride) -> RideTrim {
        load(ride)
        return cachedTrim
    }

    /// What the chart, map and scrubber draw: the trimmed window unless `full` is asked for.
    func displayed(for ride: Ride, full: Bool) -> [GPSPoint] {
        load(ride)
        return full ? cachedAll : cachedTrimmed
    }

    /// Values derived from the points (gap runs, max G, map bounds, accessibility text), computed
    /// once per screen. Each walks every point through SwiftData, which on an 8 h ride took
    /// ~0.1–0.3 s apiece on every redraw. Cleared whenever the points change.
    private var derived: [String: Any] = [:]

    /// `make`'s result for `key`, computed on first use for this ride's current points.
    /// `key` must name every input `make` reads besides the points (display window, persona, unit).
    func memoized<Value>(_ key: String, for ride: Ride, _ make: () -> Value) -> Value {
        load(ride)
        if let value = derived[key] as? Value { return value }
        let value = make()
        derived[key] = value
        return value
    }

    private func load(_ ride: Ride) {
        let current = Key(rideID: ride.id, pointCount: ride.pointCount)
        if current == key { return }
        derived = [:]
        guard let points = ride.points, !points.isEmpty else {
            key = nil
            cachedAll = []
            cachedTrimmed = []
            cachedTrim = RideTrimmer.window(for: [])
            return
        }
        // Each timestamp read goes through SwiftData; read it once per point, not once per
        // comparison (~30 per point on an 8 h ride).
        let sorted = points.map { ($0.timestamp, $0) }.sorted { $0.0 < $1.0 }.map(\.1)
        let window = RideTrimmer.window(for: sorted)
        cachedAll = sorted
        cachedTrim = window
        if window.isTrimmed, window.endIndex < sorted.count {
            cachedTrimmed = Array(sorted[window.startIndex...window.endIndex])
        } else {
            cachedTrimmed = sorted
        }
        key = current
    }
}
