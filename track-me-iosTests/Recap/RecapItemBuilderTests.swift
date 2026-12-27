import CoreLocation
import XCTest
@testable import track_me_ios

/// Each trip's labels and composer input, against Android #87's `RecapVideoPipeline` rules.
@MainActor
final class RecapItemBuilderTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()
    private lazy var wednesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 8))!

    private func route(_ points: Int) -> RecapRoute {
        let run = (0..<points).map { CLLocationCoordinate2D(latitude: 12.9 + Double($0) * 0.001, longitude: 77.6) }
        return RecapRoute(runs: [run], placeStart: run.first, placeEnd: run.last)
    }

    private func trip(km: Double, persona: RidePersona = .cycling) -> RecapSelection.Trip {
        RecapSelection.Trip(candidate: RecapTripCandidate(id: UUID(), startedAt: wednesday, distanceMeters: km * 1_000,
                                                          persona: persona), importanceRank: 0)
    }

    private func places(city: String?, codes: [String] = ["IN"]) -> RecapRoutePlaceInfo {
        RecapRoutePlaceInfo(destinationCity: city, primaryCountryCode: codes.last, primaryFlag: "🇮🇳",
                            primaryName: "India", countrySpans: [], visitedCountryCodes: codes)
    }

    func testAutoTakesItsActivityFromSpeedAsOnAndroid() {
        func kmh(_ v: Double) -> RidePersona { RecapItemBuilder.resolvePersona(.auto, averageSpeedMps: v / 3.6) }
        XCTAssertEqual(kmh(5), .walk)
        XCTAssertEqual(kmh(10), .run)
        XCTAssertEqual(kmh(20), .cycling)
        XCTAssertEqual(kmh(40), .bikeDrive)
        XCTAssertEqual(kmh(80), .carDrive)
        XCTAssertEqual(RecapItemBuilder.resolvePersona(.auto, averageSpeedMps: nil), .cycling)
        XCTAssertEqual(RecapItemBuilder.resolvePersona(.run, averageSpeedMps: 30), .run, "an explicit activity stays")
    }

    func testHistoryCandidatesResolveAuto() {
        let c = RecapHistoryEntry.candidate(id: UUID(), startedAt: wednesday, distanceMeters: 3_000, persona: .auto,
                                            averageSpeedMps: 1.2, isSample: false, pendingDelete: false)
        XCTAssertEqual(c?.persona, .walk)
    }

    func testLabelsUseTheCityOrFallBackToTheDate() {
        let found = RecapItemBuilder.prepared(trip(km: 20), route: route(5), places: places(city: "Mysuru"),
                                              localeCode: "en", calendar: calendar)
        XCTAssertEqual(found.dateLabel, "Wed 2 Dec")
        XCTAssertEqual(found.destinationLabel, "Mysuru")
        XCTAssertEqual(found.hudLine, "Wed 2 Dec · Cycling")

        let failed = RecapItemBuilder.prepared(trip(km: 20), route: route(5), places: .none, localeCode: "en", calendar: calendar)
        XCTAssertEqual(failed.destinationLabel, "Wed 2 Dec", "never Unknown, never coordinates")
    }

    func testShortTripsAreRouteCardsAndKmFollowTheUnit() {
        let short = RecapItemBuilder.prepared(trip(km: 5, persona: .walk), route: route(5), places: places(city: "Bengaluru"),
                                              localeCode: "en", calendar: calendar)
        let card = RecapItemBuilder.recapTrip(short, unit: .metric)
        XCTAssertTrue(card.isRouteCard)
        XCTAssertNotNil(card.cardShape)
        XCTAssertEqual(card.km, 5, accuracy: 1e-9)
        XCTAssertEqual(card.countryName, "India")

        let long = RecapItemBuilder.prepared(trip(km: 20), route: route(5), places: places(city: "Mysuru"),
                                             localeCode: "en", calendar: calendar)
        let drawn = RecapItemBuilder.recapTrip(long, unit: .imperial)
        XCTAssertFalse(drawn.isRouteCard, "15 km or more draws over the map")
        XCTAssertNil(drawn.cardShape)
        XCTAssertEqual(drawn.km, 20 * 0.621371, accuracy: 1e-9)
    }

    func testTheOutroCountsCitiesFromLookupsAndEveryCountryTouched() {
        let items = [
            RecapItemBuilder.prepared(trip(km: 20), route: route(5), places: places(city: "Mysuru", codes: ["IN"]),
                                      localeCode: "en", calendar: calendar),
            RecapItemBuilder.prepared(trip(km: 30), route: route(5), places: places(city: "Mysuru", codes: ["IN", "NP"]),
                                      localeCode: "en", calendar: calendar),
            RecapItemBuilder.prepared(trip(km: 8), route: route(5), places: .none, localeCode: "en", calendar: calendar),
        ]
        let counts = RecapItemBuilder.placeCounts(items)
        XCTAssertEqual(counts.cities, 1, "a date label isn't a city, and Mysuru counts once")
        XCTAssertEqual(counts.countries, 2)
    }
}
