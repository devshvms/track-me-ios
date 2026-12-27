import CoreLocation
import XCTest
@testable import track_me_ios

/// The route's places, checked with a stand-in lookup (no geocoder), against Android #87's rules.
final class RecapRoutePlacesTests: XCTestCase {
    /// A straight route east along the equator, 0°…10°: one point per degree.
    private let route = (0...10).map { CLLocationCoordinate2D(latitude: 0, longitude: Double($0)) }

    /// France west of 6.3°, Germany east of it; the city names the 1° band.
    private final class Lookup: @unchecked Sendable {
        var calls = 0
        let border: Double
        init(border: Double = 6.3) { self.border = border }
        func place(_ c: CLLocationCoordinate2D) -> RecapPlace {
            calls += 1
            return c.longitude < border
                ? RecapPlace(city: "Ville \(Int(c.longitude))", countryCode: "FR", countryName: "France")
                : RecapPlace(city: "Stadt \(Int(c.longitude))", countryCode: "DE", countryName: "Germany")
        }
    }

    func testABorderCrossingSwitchesTheLabelNearTheBorder() async {
        let lookup = Lookup()
        let info = await RecapRoutePlaces.resolve(route, checkMidpoint: true) { lookup.place($0) }
        XCTAssertEqual(info.countrySpans.map(\.name), ["France", "Germany"])
        XCTAssertEqual(info.countrySpans.first?.startFraction, 0)
        let border = info.countrySpans[1].startFraction
        XCTAssertTrue((0.63...0.66).contains(border), "the switch lands within ~2% past the border: \(border)")
        XCTAssertEqual(info.countrySpans[1].flag, "🇩🇪")
        XCTAssertEqual(info.visitedCountryCodes, ["FR", "DE"])
        XCTAssertEqual(info.destinationCity, "Stadt 10", "the end's city")
        XCTAssertEqual(info.primaryCountryCode, "DE", "the end's country")
        XCTAssertEqual(info.primaryName, "Germany")
    }

    func testAShortTripInOneCountryNeedsTwoLookups() async {
        let lookup = Lookup(border: 99)
        let info = await RecapRoutePlaces.resolve(route, checkMidpoint: false) { lookup.place($0) }
        XCTAssertEqual(lookup.calls, 2, "end and start, nothing to refine")
        XCTAssertEqual(info.countrySpans.count, 1)
        XCTAssertEqual(info.visitedCountryCodes, ["FR"])
    }

    func testTheMidpointIsCheckedOnlyForLongTrips() async {
        let lookup = Lookup(border: 99)
        _ = await RecapRoutePlaces.resolve(route, checkMidpoint: true) { lookup.place($0) }
        XCTAssertEqual(lookup.calls, 3)
    }

    func testFailedLookupsLeaveNoLabelAndNoCity() async {
        let info = await RecapRoutePlaces.resolve(route, checkMidpoint: true) { _ in .unknown }
        XCTAssertEqual(info, RecapRoutePlaceInfo(destinationCity: nil, primaryCountryCode: nil, primaryFlag: "",
                                                 primaryName: "", countrySpans: [], visitedCountryCodes: []))
    }

    func testTheCountryFallsBackToTheStartWhenTheEndIsUnknown() async {
        let info = await RecapRoutePlaces.resolve(route, checkMidpoint: false) { c in
            c.longitude == 0 ? RecapPlace(city: "Ville 0", countryCode: "FR", countryName: "France") : .unknown
        }
        XCTAssertNil(info.destinationCity)
        XCTAssertEqual(info.primaryCountryCode, "FR")
        XCTAssertEqual(info.primaryName, "France")
    }

    func testFewerThanTwoPointsHaveNoPlaces() async {
        let info = await RecapRoutePlaces.resolve(Array(route.prefix(1)), checkMidpoint: true) { _ in
            XCTFail("no lookup for a single point"); return .unknown
        }
        XCTAssertEqual(info, .none)
    }

    func testFractionsAndInterpolationFollowTheRoutesLength() {
        let f = RecapRoutePlaces.fractions(route)
        XCTAssertEqual(f.first, 0)
        XCTAssertEqual(f.last, 1)
        XCTAssertEqual(f[5], 0.5, accuracy: 1e-9)
        let c = RecapRoutePlaces.coordinate(at: 0.25, in: route, fractions: f)
        XCTAssertEqual(c.longitude, 2.5, accuracy: 1e-9)
    }
}
