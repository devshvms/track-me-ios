import CoreLocation
import XCTest
@testable import track_me_ios

@MainActor
final class RecapPreparationTests: XCTestCase {
    private let metersPerDegree = 111_320.0
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    /// A trip east, then north for the second half when `turn` is set (a straight line simplifies to
    /// its two ends, which leaves no midpoint to check, on Android too): a fix every 50 m, every 5 s.
    private func drive(meters: Double, turn: Bool = false) -> [GPSPoint] {
        stride(from: 0.0, through: meters, by: 50).enumerated().map { i, d in
            let east = turn ? min(d, meters / 2) : d
            let north = turn ? max(0, d - meters / 2) : 0
            return GPSPoint(latitude: 12.9 + north / metersPerDegree, longitude: 77.5 + east / metersPerDegree, altitude: 0,
                            accuracy: 5, speed: 10, timestamp: start.addingTimeInterval(Double(i) * 5), isPaused: false)
        }
    }

    private func selection(_ trips: [RecapTripCandidate]) -> RecapSelection {
        let window = RecapWindow(period: .month, key: "2026-11", start: start, end: start.addingTimeInterval(30 * 86_400))
        return RecapSelection(window: window,
                              trips: trips.enumerated().map { RecapSelection.Trip(candidate: $1, importanceRank: $0) },
                              totalTrips: trips.count, totalMeters: trips.reduce(0) { $0 + $1.distanceMeters },
                              omittedTrips: 0, personaCounts: [.cycling: trips.count], isEligible: true)
    }

    func testEachTripGetsItsRouteItsPlacesAndItsLabelsInOrder() async {
        let long = RecapTripCandidate(id: UUID(), startedAt: start, distanceMeters: 20_000, persona: .cycling)
        let short = RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(86_400), distanceMeters: 5_000, persona: .cycling)
        let routes = [long.id: drive(meters: 20_000, turn: true), short.id: drive(meters: 5_000)]
        var lookups = 0
        let items = await RecapPreparation.prepare(selection([long, short]), points: { routes[$0] ?? [] }, place: { c in
            lookups += 1
            return RecapPlace(city: c.longitude > 77.55 ? "East" : "West", countryCode: "IN", countryName: "India")
        }, localeCode: "en")

        XCTAssertEqual(items.map(\.candidate.id), [long.id, short.id])
        XCTAssertTrue(items.allSatisfy { $0.route.isDrawable })
        XCTAssertEqual(items[0].destinationLabel, "East", "the 20 km trip turns north past 77.55°")
        XCTAssertEqual(items[1].destinationLabel, "West")
        XCTAssertEqual(items[0].places.primaryName, "India")
        XCTAssertEqual(lookups, 5, "start, middle and end for the 20 km trip; start and end for the 5 km one")
    }

    func testATripWithNoPointsKeepsItsDateLabel() async {
        let empty = RecapTripCandidate(id: UUID(), startedAt: start, distanceMeters: 6_000, persona: .walk)
        let items = await RecapPreparation.prepare(selection([empty]), points: { _ in [] }, place: { _ in
            XCTFail("nothing to look up"); return .unknown
        }, localeCode: "en")
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].destinationLabel, items[0].dateLabel)
        XCTAssertFalse(items[0].route.isDrawable)
    }
}
