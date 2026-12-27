import CoreLocation
import XCTest
@testable import track_me_ios

@MainActor
final class RecapPreviewInputsTests: XCTestCase {
    private let metersPerDegree = 111_320.0
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    /// A trip east from its own start, one fix every 50 m, every 5 s.
    private func drive(meters: Double, latitude: Double) -> [GPSPoint] {
        stride(from: 0.0, through: meters, by: 50).enumerated().map { i, east in
            GPSPoint(latitude: latitude, longitude: 77.5 + east / metersPerDegree, altitude: 0, accuracy: 5,
                     speed: 10, timestamp: start.addingTimeInterval(Double(i) * 5), isPaused: false)
        }
    }

    private func fixture() async -> (RecapSelection, [RecapPreparedTrip], [RecapTripCandidate]) {
        let trips = [
            RecapTripCandidate(id: UUID(), startedAt: start, distanceMeters: 20_000, persona: .cycling),
            RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(86_400), distanceMeters: 6_000, persona: .walk),
            RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(2 * 86_400), distanceMeters: 30_000, persona: .carDrive),
        ]
        let window = RecapWindow(period: .month, key: "2026-11", start: start, end: start.addingTimeInterval(30 * 86_400))
        let selection = RecapSelection(window: window,
                                       trips: trips.enumerated().map { RecapSelection.Trip(candidate: $1, importanceRank: $0) },
                                       totalTrips: 5, totalMeters: 60_000, omittedTrips: 2,
                                       personaCounts: [.cycling: 2, .walk: 2, .carDrive: 1], isEligible: true)
        let points = Dictionary(uniqueKeysWithValues: trips.enumerated().map { ($1.id, drive(meters: $1.distanceMeters, latitude: 12.9 + Double($0))) })
        let prepared = await RecapPreparation.prepare(selection, points: { points[$0] ?? [] }, place: { c in
            RecapPlace(city: "City \(Int(c.latitude))", countryCode: c.latitude > 14 ? "LK" : "IN", countryName: c.latitude > 14 ? "Sri Lanka" : "India")
        }, localeCode: "en")
        return (selection, prepared, trips)
    }

    func testUntickedTripsLeaveThePlanTheRoutesAndTheTotals() async throws {
        let (selection, prepared, trips) = await fixture()
        let included: Set<UUID> = [trips[0].id, trips[2].id]
        let inputs = try XCTUnwrap(RecapPreviewInputs.make(prepared: prepared, selection: selection, included: included,
                                                           unit: .metric, localeCode: "en"))
        XCTAssertEqual(inputs.trips.map(\.km), [20, 30], "the ticked trips, in order")
        XCTAssertEqual(inputs.plan.trips.map(\.tripIndex), [0, 1], "both are long enough for their own draw")
        XCTAssertEqual(inputs.routes.count, 2)
        XCTAssertTrue(inputs.routes.allSatisfy { $0.count >= 2 })
        XCTAssertEqual(inputs.summary.tripCount, 4, "5 in the period, minus the unticked walk")
        XCTAssertEqual(inputs.summary.totalMeters, 54_000)
        XCTAssertEqual(inputs.summary.personaCounts, [.cycling: 2, .walk: 1, .carDrive: 1])
        XCTAssertEqual(inputs.summary.omittedTrips, 2 + inputs.plan.countedOnly.count)
        XCTAssertEqual(inputs.plan.countedOnly, [], "two trips fit the 50 s video")
        XCTAssertEqual(Array(inputs.text.outroLines.prefix(2)), ["4 trips · 2 cities · 2 countries", "+2 more trips"],
                       "cities and countries from the ticked trips only")
        XCTAssertFalse(inputs.text.period.isEmpty)
    }

    func testNothingTickedHasNothingToPlay() async {
        let (selection, prepared, _) = await fixture()
        XCTAssertNil(RecapPreviewInputs.make(prepared: prepared, selection: selection, included: [], unit: .metric, localeCode: "en"))
    }
}
