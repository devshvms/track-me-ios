import CoreLocation

enum RoutePrivacyTrim {
    struct Outcome {
        let points: [GPSPoint]
        let hiddenTooShortToTrim: Bool
    }

    static func distanceMeters(_ from: GPSPoint, _ to: GPSPoint) -> Double {
        CLLocation(latitude: from.latitude, longitude: from.longitude)
            .distance(from: CLLocation(latitude: to.latitude, longitude: to.longitude))
    }

    /// TASK-431 — trims a presentation-only route at both ends. Stored points are never mutated.
    /// When trim is on (`trimMeters > 0`) and total distance `<= trimMeters * 2` (400 m for the
    /// default 200 m trim), returns empty points with `hiddenTooShortToTrim = true` so the exact
    /// start and finish are never exposed.
    static func trimWithOutcome(_ points: [GPSPoint], trimMeters: Double) -> Outcome {
        guard trimMeters > 0 else { return Outcome(points: points, hiddenTooShortToTrim: false) }
        guard points.count >= 2 else { return Outcome(points: [], hiddenTooShortToTrim: !points.isEmpty) }

        var segmentDistances = [Double](repeating: 0, count: points.count - 1)
        var totalMeters = 0.0
        for index in segmentDistances.indices {
            let segment = max(0, distanceMeters(points[index], points[index + 1]))
            segmentDistances[index] = segment
            totalMeters += segment
        }

        guard totalMeters > trimMeters * 2 else {
            return Outcome(points: [], hiddenTooShortToTrim: true)
        }

        var startIndex = 0
        var startMeters = 0.0
        while startIndex < points.count - 1 && startMeters < trimMeters {
            startMeters += segmentDistances[startIndex]
            startIndex += 1
        }

        var endIndex = points.count - 1
        var endMeters = 0.0
        while endIndex > 0 && endMeters < trimMeters {
            endMeters += segmentDistances[endIndex - 1]
            endIndex -= 1
        }

        if startIndex < endIndex {
            return Outcome(points: Array(points[startIndex...endIndex]), hiddenTooShortToTrim: false)
        }
        return Outcome(points: [], hiddenTooShortToTrim: true)
    }

    /// Returns a presentation-only route trimmed at both ends, or empty when too short to trim safely.
    static func trim(_ points: [GPSPoint], trimMeters: Double) -> [GPSPoint] {
        trimWithOutcome(points, trimMeters: trimMeters).points
    }
}
