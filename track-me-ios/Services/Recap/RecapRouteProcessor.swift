import CoreGraphics
import CoreLocation

/// One recap trip's line (SCOPE_1.9.8 §13). It is always the rider's own recorded track, never an
/// invented one.
nonisolated struct RecapRoute {
    /// The recorded runs, each cleaned, simplified and smoothed. The space between two runs is an
    /// unrecorded gap, drawn as a thin dashed straight line from one run's end to the next run's
    /// start. Holding runs rather than one line means a renderer can't draw a solid path through a
    /// gap: it never has one.
    let runs: [[CLLocationCoordinate2D]]
    /// The ends for place names only, which are rounded to about 1 km before any lookup. Never
    /// drawn. When the trip is too short to trim, `runs` is empty and these fall back to the raw ends.
    let placeStart: CLLocationCoordinate2D?
    let placeEnd: CLLocationCoordinate2D?

    var isDrawable: Bool { runs.contains { $0.count >= 2 } }
    var gapCount: Int { max(0, runs.count - 1) }

    /// The runs as one point list for projecting into a map shot, plus the gap segments: index
    /// `i` means the segment from point `i` to point `i + 1` crosses a gap and is drawn dashed
    /// (`RecapTrip.gapSegments`, as on Android). Projection keeps indices, so they hold for the
    /// projected points too.
    var flattened: (points: [CLLocationCoordinate2D], gapSegments: Set<Int>) {
        var points: [CLLocationCoordinate2D] = []
        var gapSegments = Set<Int>()
        for run in runs where !run.isEmpty {
            if !points.isEmpty { gapSegments.insert(points.count - 1) }
            points += run
        }
        return (points, gapSegments)
    }

    /// The shape for a route card (§13: walks, runs and short rides become route cards at their
    /// city, with no map under them): the flattened points fitted into 0.08…0.92 of a unit box with
    /// one scale for both axes, as Android's card and the share cards do. Indices match
    /// `flattened`, so its `gapSegments` hold here too. Nil when there's nothing to draw.
    var cardShape: [CGPoint]? {
        let points = flattened.points
        guard points.count >= 2,
              let projection = RouteProjection.fit(points.map { TemplateCoordinate(latitude: $0.latitude, longitude: $0.longitude) },
                                                   in: CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)) else { return nil }
        return points.map {
            let p = projection.project(TemplateCoordinate(latitude: $0.latitude, longitude: $0.longitude))
            return CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
        }
    }
}

/// A GPS fix as the pure steps need it: raw position for distances, display position for drawing.
nonisolated struct RecapTrackSample {
    let raw: CLLocationCoordinate2D
    let drawn: CLLocationCoordinate2D
    let time: Date
}

/// §13's order:
/// 1. Trim the first and last 300 m.
/// 2. Split at unrecorded gaps (the same `RideGaps` rule as the ride screen and share cards).
/// 3. Drop GPS spikes and standing-still jitter.
/// 4. Simplify with Douglas–Peucker at about 0.3% of the trip's size.
/// 5. Smooth with one Chaikin pass.
///
/// The thresholds match Android's `RecapRouteProcessor` (And #87), so a trip draws the same line
/// on both platforms.
enum RecapRouteProcessor {
    static let privacyTrimMeters: Double = 300
    nonisolated static let minJitterMeters: Double = 4
    nonisolated static let spikeWindowSeconds: TimeInterval = 10
    nonisolated static let spikeSpeedMultiplier: Double = 1.5
    nonisolated static let simplifyFraction: Double = 0.003
    nonisolated static let minSimplifyDegrees: Double = 0.00003

    static func process(_ points: [GPSPoint], persona: RidePersona) -> RecapRoute {
        let sorted = points.sorted { $0.timestamp < $1.timestamp }
        let fallback = RecapRoute(runs: [], placeStart: sorted.first?.coordinate, placeEnd: sorted.last?.coordinate)
        let trimmed = RoutePrivacyTrim.trimWithOutcome(sorted, trimMeters: privacyTrimMeters)
        guard !trimmed.hiddenTooShortToTrim, trimmed.points.count >= 2 else { return fallback }

        let epsilon = simplifyTolerance(trimmed.points.map(\.coordinate))
        let ceiling = RideGaps.maxPlausibleSpeedMetersPerSecond(for: persona) * spikeSpeedMultiplier
        let runs: [[CLLocationCoordinate2D]] = RideGaps.recordedRuns(trimmed.points, persona: persona).compactMap { run in
            let samples = run.map { RecapTrackSample(raw: $0.rawCoordinate, drawn: $0.coordinate, time: $0.timestamp) }
            let kept = dropSpikesAndJitter(samples, speedCeiling: ceiling)
            guard kept.count >= 2 else { return nil }
            return chaikinOnce(douglasPeucker(kept, epsilon: epsilon))
        }
        guard let first = runs.first?.first, let last = runs.last?.last else { return fallback }
        return RecapRoute(runs: runs, placeStart: first, placeEnd: last)
    }

    /// The Douglas–Peucker tolerance in degrees: 0.3% of the trimmed track's diagonal, with a floor
    /// so a short walk isn't kept point for point.
    nonisolated static func simplifyTolerance(_ coordinates: [CLLocationCoordinate2D]) -> Double {
        guard let first = coordinates.first else { return minSimplifyDegrees }
        var minLat = first.latitude, maxLat = first.latitude, minLon = first.longitude, maxLon = first.longitude
        for c in coordinates {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        return max(minSimplifyDegrees, hypot(maxLat - minLat, maxLon - minLon) * simplifyFraction)
    }

    /// Drops a fix that implies more than 1.5× the activity's plausible speed within 10 s of the last
    /// kept one (a spike), or that sits under 4 m from it (standing still). The first fix always
    /// stays; the last stays unless it is a spike.
    nonisolated static func dropSpikesAndJitter(_ run: [RecapTrackSample], speedCeiling: Double) -> [CLLocationCoordinate2D] {
        guard run.count > 2, var previous = run.first, let last = run.last else { return run.map(\.drawn) }
        var kept = [previous]
        func step(to sample: RecapTrackSample) -> (meters: Double, isSpike: Bool) {
            let meters = CLLocation(latitude: previous.raw.latitude, longitude: previous.raw.longitude)
                .distance(from: CLLocation(latitude: sample.raw.latitude, longitude: sample.raw.longitude))
            let seconds = sample.time.timeIntervalSince(previous.time)
            return (meters, seconds > 0 && seconds <= spikeWindowSeconds && meters / seconds > speedCeiling)
        }
        for sample in run.dropFirst().dropLast() {
            let move = step(to: sample)
            if move.isSpike || move.meters < minJitterMeters { continue }
            kept.append(sample)
            previous = sample
        }
        let end = step(to: last)
        if !end.isSpike, kept.count == 1 || end.meters > 0 { kept.append(last) }
        return kept.map(\.drawn)
    }

    /// Douglas–Peucker in degree space (as on Android), iterative so a long track can't overflow
    /// the stack. The ends always stay.
    nonisolated static func douglasPeucker(_ points: [CLLocationCoordinate2D], epsilon: Double) -> [CLLocationCoordinate2D] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var spans = [(0, points.count - 1)]
        while let (start, end) = spans.popLast() {
            guard end > start + 1 else { continue }
            var farthest = 0.0, index = start
            for i in (start + 1)..<end {
                let d = distanceToSegment(points[i], points[start], points[end])
                if d > farthest { farthest = d; index = i }
            }
            if farthest > epsilon {
                keep[index] = true
                spans.append((start, index))
                spans.append((index, end))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    /// One Chaikin corner-cutting pass that keeps both ends. Every new point lies on the simplified
    /// line, so smoothing never moves the route further from the track than simplifying did.
    nonisolated static func chaikinOnce(_ points: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var out = [first]
        out.reserveCapacity(points.count * 2)
        for (a, b) in zip(points, points.dropFirst()) {
            out.append(CLLocationCoordinate2D(latitude: a.latitude * 0.75 + b.latitude * 0.25,
                                              longitude: a.longitude * 0.75 + b.longitude * 0.25))
            out.append(CLLocationCoordinate2D(latitude: a.latitude * 0.25 + b.latitude * 0.75,
                                              longitude: a.longitude * 0.25 + b.longitude * 0.75))
        }
        out.append(last)
        return out
    }

    /// Distance in degrees from `p` to the segment `a`–`b`.
    nonisolated static func distanceToSegment(_ p: CLLocationCoordinate2D, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dx = b.longitude - a.longitude, dy = b.latitude - a.latitude
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 1e-18 else { return hypot(p.longitude - a.longitude, p.latitude - a.latitude) }
        let t = min(1, max(0, ((p.longitude - a.longitude) * dx + (p.latitude - a.latitude) * dy) / lengthSquared))
        return hypot(p.longitude - (a.longitude + t * dx), p.latitude - (a.latitude + t * dy))
    }
}
