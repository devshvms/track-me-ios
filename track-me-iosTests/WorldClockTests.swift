import XCTest
@testable import track_me_ios

@MainActor
final class WorldClockTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    func testRegionSettingWins() {
        XCTAssertEqual(WorldClock.country(region: "in", timeZone: TimeZone(identifier: "Europe/Berlin")!), "IN")
        XCTAssertEqual(WorldClock.country(region: "BR", timeZone: TimeZone(identifier: "Asia/Tokyo")!), "BR")
    }

    func testTimeZoneWhenThereIsNoRegion() {
        XCTAssertEqual(WorldClock.country(region: nil, timeZone: TimeZone(identifier: "Asia/Kolkata")!), "IN")
        XCTAssertEqual(WorldClock.country(region: nil, timeZone: TimeZone(identifier: "America/Manaus")!), "BR")
        XCTAssertEqual(WorldClock.country(region: nil, timeZone: TimeZone(identifier: "Asia/Jayapura")!), "ID")
    }

    func testNonCountryRegionsFallBackToTheTimeZone() {
        // "001" (World) and "150" (Europe) are UN M.49 areas, not countries.
        XCTAssertEqual(WorldClock.country(region: "001", timeZone: TimeZone(identifier: "Asia/Manila")!), "PH")
        XCTAssertEqual(WorldClock.country(region: "150", timeZone: TimeZone(identifier: "Europe/Berlin")!), "DE")
    }

    func testUnknownEverythingUsesTheDefault() {
        XCTAssertEqual(WorldClock.country(region: nil, timeZone: TimeZone(identifier: "Africa/Nairobi")!), "US")
    }

    func testSeasonUsesTheLocalMonthFromZero() {
        // 31 Dec 20:00 UTC is already 1 Jan in India.
        let now = date("2026-12-31T20:00:00Z")
        XCTAssertEqual(WorldClock.season(now: now, locale: Locale(identifier: "hi_IN"), calendar: calendar("Asia/Kolkata")),
                       .setSeason(country: "IN", month: 0))
        XCTAssertEqual(WorldClock.season(now: now, locale: Locale(identifier: "de_DE"), calendar: calendar("Europe/Berlin")),
                       .setSeason(country: "DE", month: 11))
    }

    func testTimeIsTheLocalHourAsAFraction() {
        XCTAssertEqual(WorldClock.time(now: date("2026-12-24T09:15:00Z"), calendar: calendar("Asia/Kolkata")), .setTime(hour: 14.75))
        XCTAssertEqual(WorldClock.time(now: date("2026-12-24T00:00:00Z"), calendar: calendar("UTC")), .setTime(hour: 0))
    }

    func testSeasonEncodesForTheBridge() throws {
        let js = try WorldClock.season(now: date("2026-07-01T12:00:00Z"), locale: Locale(identifier: "pt_BR"), calendar: calendar("America/Sao_Paulo")).javaScript()
        XCTAssertEqual(js, #"window.TrackMeWorld.setSeason({"country":"BR","month":6})"#)
    }
}
