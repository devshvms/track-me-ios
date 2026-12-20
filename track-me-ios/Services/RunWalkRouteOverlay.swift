import CoreLocation
import Foundation

/// TASK-420 (R1/R2) — storage-agnostic route coordinate/sample for Run/Walk markers and de-jitter.
nonisolated struct RouteOverlaySample: Equatable, Sendable {
    let rawIndex: Int
    let latitude: Double
    let longitude: Double
    let timestampMillis: Int64
    let isPaused: Bool
    let cumulativeDistanceMeters: Double?
}

/// One completed canonical km/mile marker anchored to an original `rawIndex`.
nonisolated struct RouteDistanceMarker: Identifiable, Equatable, Sendable {
    let unitNumber: Int
    let rawIndex: Int
    let latitude: Double
    let longitude: Double
    let timestampMillis: Int64
    let bearingDegrees: Double

    var id: String { "\(unitNumber)-\(rawIndex)" }
}

/// One visible map shield — either a single pass ("2") or a colliding group ("2 · 5").
nonisolated struct RouteMarkerCluster: Identifiable, Equatable, Sendable {
    let markers: [RouteDistanceMarker]
    let latitude: Double
    let longitude: Double
    let label: String

    var id: String { label + "-\(markers.first?.rawIndex ?? 0)" }
    var isMultiPass: Bool { markers.count > 1 }
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// TASK-420 (R3) — pedestrian path-matching contract (fail-closed stub in v1.9.6).
nonisolated enum PathMatchResult: Equatable, Sendable {
    case recordedTraceFallback([CLLocationCoordinate2D])
    case matched([CLLocationCoordinate2D])
}

extension CLLocationCoordinate2D: @retroactive Equatable {
    public static func == (lhs: CLLocationCoordinate2D, rhs: CLLocationCoordinate2D) -> Bool {
        lhs.latitude == rhs.latitude && lhs.longitude == rhs.longitude
    }
}

protocol PathMatchingProvider {
    func matchPedestrianPath(
        coordinates: [CLLocationCoordinate2D],
        persona: RidePersona
    ) -> PathMatchResult
}

struct NoOpPathMatchingProvider: PathMatchingProvider {
    func matchPedestrianPath(
        coordinates: [CLLocationCoordinate2D],
        persona: RidePersona
    ) -> PathMatchResult {
        .recordedTraceFallback(coordinates)
    }
}

nonisolated enum RunWalkRouteOverlay {
    static let metersPerKm: Double = 1_000.0
    static let metersPerMile: Double = 1_609.344
    static let maxDejitterDisplacementMeters: Double = 3.5
    private static let maxNeighborStepMeters: Double = 25.0

    static func isEligible(_ persona: RidePersona) -> Bool {
        persona == .run || persona == .walk
    }

    /// R1: thinner density-aware stroke width (pt) for Run/Walk so parallel paths stay legible.
    static func strokeWidthPt(persona: RidePersona, isZoomedIn: Bool) -> Double {
        guard isEligible(persona) else { return 5.0 }
        return isZoomedIn ? 3.8 : 2.8
    }

    /// R1: gentle display-only de-jitter capped at `maxDisplacementMeters`. Never alters distance.
    static func dejitterDisplayCoordinates(
        _ coordinates: [CLLocationCoordinate2D],
        maxDisplacementMeters: Double = maxDejitterDisplacementMeters
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count >= 3 else { return coordinates }
        var result: [CLLocationCoordinate2D] = []
        result.reserveCapacity(coordinates.count)
        result.append(coordinates[0])
        for i in 1..<(coordinates.count - 1) {
            let prev = coordinates[i - 1]
            let curr = coordinates[i]
            let next = coordinates[i + 1]
            let dPrev = haversineMeters(prev.latitude, prev.longitude, curr.latitude, curr.longitude)
            let dNext = haversineMeters(curr.latitude, curr.longitude, next.latitude, next.longitude)
            if dPrev > maxNeighborStepMeters || dNext > maxNeighborStepMeters {
                result.append(curr)
                continue
            }
            let avgLat = (prev.latitude + curr.latitude * 2.0 + next.latitude) * 0.25
            let avgLng = (prev.longitude + curr.longitude * 2.0 + next.longitude) * 0.25
            let shift = haversineMeters(curr.latitude, curr.longitude, avgLat, avgLng)
            if shift <= maxDisplacementMeters || shift < 1e-6 {
                result.append(CLLocationCoordinate2D(latitude: avgLat, longitude: avgLng))
            } else {
                let ratio = maxDisplacementMeters / shift
                result.append(CLLocationCoordinate2D(
                    latitude: curr.latitude + (avgLat - curr.latitude) * ratio,
                    longitude: curr.longitude + (avgLng - curr.longitude) * ratio
                ))
            }
        }
        result.append(coordinates[coordinates.count - 1])
        return result
    }

    /// R3: always returns recorded trace when switch is off or provider declines.
    static func resolveDisplayPath(
        recordedCoordinates: [CLLocationCoordinate2D],
        persona: RidePersona,
        isPathMatchingEnabled: Bool,
        provider: PathMatchingProvider = NoOpPathMatchingProvider()
    ) -> [CLLocationCoordinate2D] {
        guard isPathMatchingEnabled, isEligible(persona), recordedCoordinates.count >= 2 else {
            return recordedCoordinates
        }
        switch provider.matchPedestrianPath(coordinates: recordedCoordinates, persona: persona) {
        case .matched(let coords):
            return coords.isEmpty ? recordedCoordinates : coords
        case .recordedTraceFallback(let coords):
            return coords.isEmpty ? recordedCoordinates : coords
        }
    }

    /// R2: computes one marker per completed km (or mile) using canonical distance.
    static func buildDistanceMarkers(
        samples: [RouteOverlaySample],
        imperial: Bool = false,
        authoritativeTotalDistanceMeters: Double? = nil
    ) -> [RouteDistanceMarker] {
        guard samples.count >= 2 else { return [] }
        let unitMeters = imperial ? metersPerMile : metersPerKm
        let cumDist = canonicalCumulativeDistances(samples, authoritativeTotalDistanceMeters: authoritativeTotalDistanceMeters)
        guard let total = cumDist.last else { return [] }
        let maxCompleted = Int(floor(total / unitMeters))
        guard maxCompleted > 0 else { return [] }

        var markers: [RouteDistanceMarker] = []
        markers.reserveCapacity(maxCompleted)
        var cursor = 0
        for unit in 1...maxCompleted {
            let target = Double(unit) * unitMeters
            while cursor < cumDist.count - 2 && cumDist[cursor + 1] < target {
                cursor += 1
            }
            let a = samples[cursor]
            let b = samples[cursor + 1]
            let dA = cumDist[cursor]
            let dB = cumDist[cursor + 1]
            let frac = dB > dA ? min(max((target - dA) / (dB - dA), 0.0), 1.0) : 0.0
            let lat = a.latitude + (b.latitude - a.latitude) * frac
            let lng = a.longitude + (b.longitude - a.longitude) * frac
            let ts = a.timestampMillis + Int64(Double(b.timestampMillis - a.timestampMillis) * frac)
            let anchorIndex = frac <= 0.5 ? a.rawIndex : b.rawIndex
            let bearing = bearingDegrees(a.latitude, a.longitude, b.latitude, b.longitude)
            markers.append(RouteDistanceMarker(
                unitNumber: unit,
                rawIndex: anchorIndex,
                latitude: lat,
                longitude: lng,
                timestampMillis: ts,
                bearingDegrees: bearing
            ))
        }
        return markers
    }

    /// R2: reduces overview clutter and merges colliding markers into `"2 · 5"` clusters.
    static func clusterMarkers(
        _ markers: [RouteDistanceMarker],
        overviewScale: Bool,
        clusterRadiusMeters: Double? = nil
    ) -> [RouteMarkerCluster] {
        guard !markers.isEmpty else { return [] }
        let radius = clusterRadiusMeters ?? (overviewScale ? 110.0 : 40.0)
        let filtered: [RouteDistanceMarker]
        if overviewScale && markers.count > 10 {
            let stride = markers.count > 24 ? 5 : 2
            let lastUnit = markers.last?.unitNumber ?? -1
            filtered = markers.filter { $0.unitNumber == 1 || $0.unitNumber % stride == 0 || $0.unitNumber == lastUnit }
        } else {
            filtered = markers
        }

        var groups: [[RouteDistanceMarker]] = []
        for marker in filtered {
            if let idx = groups.firstIndex(where: { group in
                let centerLat = group.reduce(0.0) { $0 + $1.latitude } / Double(group.count)
                let centerLng = group.reduce(0.0) { $0 + $1.longitude } / Double(group.count)
                return haversineMeters(centerLat, centerLng, marker.latitude, marker.longitude) <= radius
            }) {
                groups[idx].append(marker)
            } else {
                groups.append([marker])
            }
        }

        return groups.map { group in
            let ordered = group.sorted { $0.unitNumber < $1.unitNumber }
            let label: String
            if ordered.count == 1 {
                label = "\(ordered[0].unitNumber)"
            } else if ordered.count <= 3 {
                label = ordered.map { "\($0.unitNumber)" }.joined(separator: " · ")
            } else {
                label = "\(ordered[0].unitNumber) · \(ordered[1].unitNumber) +\(ordered.count - 2)"
            }
            let lat = ordered.reduce(0.0) { $0 + $1.latitude } / Double(ordered.count)
            let lng = ordered.reduce(0.0) { $0 + $1.longitude } / Double(ordered.count)
            return RouteMarkerCluster(markers: ordered, latitude: lat, longitude: lng, label: label)
        }
    }

    @MainActor
    static func snapshotSamples(from points: [GPSPoint]) -> [RouteOverlaySample] {
        points.enumerated().map { index, point in
            RouteOverlaySample(
                rawIndex: index,
                latitude: point.coordinate.latitude,
                longitude: point.coordinate.longitude,
                timestampMillis: Int64((point.timestamp.timeIntervalSince1970 * 1_000.0).rounded()),
                isPaused: point.isPaused,
                cumulativeDistanceMeters: point.cumulativeDistanceMeters.flatMap { $0.isFinite ? $0 : nil }
            )
        }
    }

    static func canonicalCumulativeDistances(
        _ samples: [RouteOverlaySample],
        authoritativeTotalDistanceMeters: Double? = nil
    ) -> [Double] {
        var result = [Double](repeating: 0.0, count: samples.count)
        let checkpointCount = samples.filter { $0.cumulativeDistanceMeters != nil }.count
        if checkpointCount >= max(2, samples.count / 2) {
            var running = 0.0
            for i in samples.indices {
                if let cp = samples[i].cumulativeDistanceMeters, cp.isFinite {
                    running = max(running, cp)
                }
                result[i] = running
            }
            return result
        }
        var running = 0.0
        for i in 1..<samples.count {
            let prev = samples[i - 1]
            let curr = samples[i]
            if !prev.isPaused && !curr.isPaused {
                running += haversineMeters(prev.latitude, prev.longitude, curr.latitude, curr.longitude)
            }
            result[i] = running
        }
        if let official = authoritativeTotalDistanceMeters, official.isFinite, official >= 0.0, running > 0.0 {
            let scale = official / running
            for i in result.indices {
                result[i] = min(result[i] * scale, official)
            }
        }
        return result
    }

    static func haversineMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let a = sin(dLat / 2) * sin(dLat / 2) +
            cos(rLat1) * cos(rLat2) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    static func bearingDegrees(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let rLat1 = lat1 * .pi / 180.0
        let rLat2 = lat2 * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let y = sin(dLon) * cos(rLat2)
        let x = cos(rLat1) * sin(rLat2) - sin(rLat1) * cos(rLat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }
}
