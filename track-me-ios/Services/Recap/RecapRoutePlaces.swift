import CoreLocation
import Foundation

/// Where the country label switches along a route (§13: "flag and name, switching when a route
/// crosses"). `startFraction` is the share of the route's length where the span begins.
nonisolated struct RecapCountrySpan: Equatable, Sendable {
    let startFraction: Double
    let flag: String
    let name: String
}

/// A trip's places for the recap: the destination city for its pill, the country for its label,
/// the spans where that label switches, and every country it touched (the outro's count).
nonisolated struct RecapRoutePlaceInfo: Equatable, Sendable {
    let destinationCity: String?
    let primaryCountryCode: String?
    let primaryFlag: String
    let primaryName: String
    let countrySpans: [RecapCountrySpan]
    /// In route order.
    let visitedCountryCodes: [String]

    static let none = RecapRoutePlaceInfo(destinationCity: nil, primaryCountryCode: nil, primaryFlag: "", primaryName: "",
                                          countrySpans: [], visitedCountryCodes: [])
}

/// The twin of Android #87's `resolveTrimmedRoutePlaces` (7a76cde): look up the route's end and
/// start, and its midpoint for trips drawn on their own (15 km or more); where two neighbouring
/// lookups disagree on the country, halve the stretch between them (down to 2% of the route, at
/// most 5 times) to place the border. The destination is the end's city; the country is the
/// end's, else the start's. `place` is the lookup, `RecapPlaceResolver.resolve` in the app.
nonisolated enum RecapRoutePlaces {
    static let refineMinFraction = 0.02
    static let refineMaxDepth = 5

    /// Cumulative share of the route's length at each point, by plain coordinate distance, as Android.
    static func fractions(_ coordinates: [CLLocationCoordinate2D]) -> [Double] {
        guard coordinates.count > 1 else { return coordinates.map { _ in 0 } }
        var cumulative = [0.0]
        for i in 1..<coordinates.count {
            let a = coordinates[i - 1], b = coordinates[i]
            cumulative.append(cumulative[i - 1] + hypot(b.latitude - a.latitude, b.longitude - a.longitude))
        }
        let total = cumulative.last ?? 0
        let last = Double(coordinates.count - 1)
        return cumulative.enumerated().map { total > 0 ? $1 / total : Double($0) / last }
    }

    static func coordinate(at fraction: Double, in coordinates: [CLLocationCoordinate2D],
                           fractions: [Double]) -> CLLocationCoordinate2D {
        guard let first = coordinates.first, let last = coordinates.last else { return kCLLocationCoordinate2DInvalid }
        if fraction <= 0 { return first }
        if fraction >= 1 { return last }
        for i in 1..<fractions.count where fraction <= fractions[i] {
            let span = max(fractions[i] - fractions[i - 1], 1e-6)
            let alpha = min(1, max(0, (fraction - fractions[i - 1]) / span))
            let a = coordinates[i - 1], b = coordinates[i]
            return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * alpha,
                                          longitude: a.longitude + (b.longitude - a.longitude) * alpha)
        }
        return last
    }

    static func resolve(_ coordinates: [CLLocationCoordinate2D], checkMidpoint: Bool,
                        place lookup: (CLLocationCoordinate2D) async -> RecapPlace) async -> RecapRoutePlaceInfo {
        guard coordinates.count >= 2 else { return .none }
        let fractions = fractions(coordinates)

        // One lookup per ~1 km cell within this trip, as Android's grid cache.
        var grid: [String: RecapPlace] = [:]
        func place(_ c: CLLocationCoordinate2D) async -> RecapPlace {
            let key = "\(RecapPlaceResolver.roundedToAboutOneKm(c.latitude)),\(RecapPlaceResolver.roundedToAboutOneKm(c.longitude))"
            if let hit = grid[key] { return hit }
            let found = await lookup(c)
            grid[key] = found
            return found
        }

        var sampled: [Double: RecapPlace] = [:]
        let last = coordinates.count - 1
        sampled[fractions[last]] = await place(coordinates[last])
        sampled[fractions[0]] = await place(coordinates[0])
        if checkMidpoint && coordinates.count >= 3 {
            let mid = fractions.indices.min { abs(fractions[$0] - 0.5) < abs(fractions[$1] - 0.5) } ?? 0
            if mid > 0 && mid < last && sampled[fractions[mid]] == nil {
                sampled[fractions[mid]] = await place(coordinates[mid])
            }
        }

        func refine(_ lo: Double, _ hi: Double, depth: Int) async {
            guard hi - lo > refineMinFraction, depth < refineMaxDepth,
                  let loCode = sampled[lo]?.countryCode, let hiCode = sampled[hi]?.countryCode, loCode != hiCode else { return }
            let midFraction = (lo + hi) / 2
            if sampled[midFraction] == nil {
                sampled[midFraction] = await place(coordinate(at: midFraction, in: coordinates, fractions: fractions))
            }
            guard let midCode = sampled[midFraction]?.countryCode else { return }
            if midCode != loCode { await refine(lo, midFraction, depth: depth + 1) }
            if midCode != hiCode { await refine(midFraction, hi, depth: depth + 1) }
        }
        let initial = sampled.keys.sorted()
        for i in 0..<(initial.count - 1) {
            await refine(initial[i], initial[i + 1], depth: 0)
        }

        var spans: [RecapCountrySpan] = []
        var visited: [String] = []
        var lastKey: String?
        for fraction in sampled.keys.sorted() {
            guard let p = sampled[fraction] else { continue }
            if let code = p.countryCode, !visited.contains(code) { visited.append(code) }
            let name = p.countryName ?? ""
            if p.countryCode == nil && name.isEmpty { continue }
            let key = "\(p.countryCode ?? "")|\(name)"
            if key != lastKey {
                spans.append(RecapCountrySpan(startFraction: spans.isEmpty ? 0 : fraction,
                                              flag: RecapPlaceResolver.flagEmoji(p.countryCode), name: name))
                lastKey = key
            }
        }
        let end = sampled[fractions[last]] ?? .unknown
        let start = sampled[fractions[0]] ?? .unknown
        let primaryCode = end.countryCode ?? start.countryCode
        return RecapRoutePlaceInfo(destinationCity: end.city,
                                   primaryCountryCode: primaryCode,
                                   primaryFlag: RecapPlaceResolver.flagEmoji(primaryCode),
                                   primaryName: end.countryName ?? start.countryName ?? "",
                                   countrySpans: spans,
                                   visitedCountryCodes: visited)
    }
}
