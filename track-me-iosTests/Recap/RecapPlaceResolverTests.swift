import CoreLocation
import XCTest
@testable import track_me_ios

/// TASK-465: recap place names (SCOPE_1.9.8 §13). Synthetic points and invented names only.
@MainActor
final class RecapPlaceResolverTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var asked: [(lat: Double, lon: Double, locale: String)] = []

    override func setUp() {
        super.setUp()
        suite = "recap-place-test-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        asked = []
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func resolver(returning parts: RecapPlaceParts?, timeout: Double = 2.5) -> RecapPlaceResolver {
        RecapPlaceResolver(defaults: defaults, timeoutSeconds: timeout) { [weak self] location, locale in
            self?.asked.append((location.coordinate.latitude, location.coordinate.longitude, locale.identifier))
            return parts
        }
    }

    private let northtown = RecapPlaceParts(locality: "Northtown", subAdministrativeArea: "North County",
                                            administrativeArea: "North Region", isoCountryCode: "fr", country: "France")

    func testOnlyAPointRoundedToAboutOneKmIsLookedUp() async {
        let place = await resolver(returning: northtown).resolve(CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678), localeCode: "en")
        XCTAssertEqual(place.city, "Northtown")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].lat, 10.12, accuracy: 1e-9)
        XCTAssertEqual(asked[0].lon, 20.57, accuracy: 1e-9)
        XCTAssertEqual(RecapPlaceResolver.roundedToAboutOneKm(-0.125), -0.12, accuracy: 1e-9, "half up, as on Android")
    }

    func testTheCityIsTheFirstNonBlankOfLocalitySubAreaArea() {
        let en = Locale(identifier: "en")
        let noLocality = RecapPlaceParts(locality: "  ", subAdministrativeArea: "North County", administrativeArea: "North Region",
                                         isoCountryCode: nil, country: nil)
        XCTAssertEqual(RecapPlaceResolver.place(from: noLocality, locale: en).city, "North County")
        let onlyArea = RecapPlaceParts(locality: nil, subAdministrativeArea: nil, administrativeArea: "North Region",
                                       isoCountryCode: nil, country: nil)
        XCTAssertEqual(RecapPlaceResolver.place(from: onlyArea, locale: en).city, "North Region")
    }

    func testTheCountryNameIsInTheAppLanguageWithItsFlag() {
        let place = RecapPlaceResolver.place(from: northtown, locale: Locale(identifier: "de"))
        XCTAssertEqual(place.countryCode, "FR")
        XCTAssertEqual(place.countryName, "Frankreich")
        XCTAssertEqual(place.flag, "🇫🇷")
        let odd = RecapPlaceParts(locality: nil, subAdministrativeArea: nil, administrativeArea: nil, isoCountryCode: "F1", country: "Freedonia")
        let oddPlace = RecapPlaceResolver.place(from: odd, locale: Locale(identifier: "en"))
        XCTAssertNil(oddPlace.countryCode)
        XCTAssertEqual(oddPlace.countryName, "Freedonia")
        XCTAssertEqual(oddPlace.flag, "")
    }

    func testAnswersAreCachedPerLanguageAndKilometre() async {
        let r = resolver(returning: northtown)
        _ = await r.resolve(CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678), localeCode: "en")
        let nearby = await r.resolve(CLLocationCoordinate2D(latitude: 10.1201, longitude: 20.5711), localeCode: "en")
        XCTAssertEqual(nearby.city, "Northtown")
        XCTAssertEqual(asked.count, 1, "the same 1 km cell comes from the cache")
        _ = await r.resolve(CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678), localeCode: "ja")
        XCTAssertEqual(asked.count, 2, "another language asks again")
        let fresh = await RecapPlaceResolver(defaults: defaults) { _, _ in nil }
            .resolve(CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678), localeCode: "en")
        XCTAssertEqual(fresh.city, "Northtown", "the cache outlives the resolver")
    }

    func testAFailedLookupIsNotCachedAndFallsBackToTheDate() async throws {
        let r = resolver(returning: nil)
        let point = CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678)
        let place = await r.resolve(point, localeCode: "en")
        XCTAssertEqual(place, .unknown)
        _ = await r.resolve(point, localeCode: "en")
        XCTAssertEqual(asked.count, 2, "a failure is tried again next time")

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
        let pill = place.pillText(tripStart: sunday, localeCode: "en", calendar: calendar)
        XCTAssertTrue(pill.contains("Sun") && pill.contains("Dec") && pill.contains("20"), pill)
        XCTAssertFalse(pill.localizedCaseInsensitiveContains("unknown"))
        XCTAssertEqual(RecapPlace(city: "Northtown", countryCode: nil, countryName: nil)
            .pillText(tripStart: sunday, localeCode: "en", calendar: calendar), "Northtown")
    }

    func testASlowLookupGivesUpAtTheTimeLimit() async {
        let r = RecapPlaceResolver(defaults: defaults, timeoutSeconds: 0.2) { _, _ in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return RecapPlaceParts(locality: "Late", subAdministrativeArea: nil, administrativeArea: nil, isoCountryCode: nil, country: nil)
        }
        let started = Date()
        let place = await r.resolve(CLLocationCoordinate2D(latitude: 10.1234, longitude: 20.5678), localeCode: "en")
        XCTAssertEqual(place, .unknown)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testNoPointMeansNoLookup() async {
        let r = resolver(returning: northtown)
        let none = await r.resolve(nil, localeCode: "en")
        let invalid = await r.resolve(CLLocationCoordinate2D(latitude: 200, longitude: 0), localeCode: "en")
        XCTAssertEqual(none, .unknown)
        XCTAssertEqual(invalid, .unknown)
        XCTAssertTrue(asked.isEmpty)
    }
}
