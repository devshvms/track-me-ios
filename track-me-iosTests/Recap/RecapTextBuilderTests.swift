import XCTest
@testable import track_me_ios

/// The recap's words, checked against Android #87's `buildRecapText` rules.
@MainActor
final class RecapTextBuilderTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func summary(trips: Int, omitted: Int = 0, personas: [RidePersona: Int] = [:]) -> RecapHistoryEntry.Summary {
        RecapHistoryEntry.Summary(tripCount: trips, totalMeters: 42_000, omittedTrips: omitted, personaCounts: personas)
    }

    func testPeriodTitlesNameTheWeeksSundayTheMonthAndTheYear() throws {
        let week = try XCTUnwrap(RecapWindows.week(startingOn: day(2026, 12, 14), calendar: calendar))
        XCTAssertEqual(RecapTextBuilder.periodTitle(week, localeCode: "en", calendar: calendar), "Week · 14 Dec–20 Dec")
        let month = try XCTUnwrap(RecapWindows.month(startingOn: day(2026, 11, 1), calendar: calendar))
        XCTAssertEqual(RecapTextBuilder.periodTitle(month, localeCode: "en", calendar: calendar), "NOVEMBER 2026")
        XCTAssertEqual(RecapTextBuilder.periodTitle(month, localeCode: "fr", calendar: calendar), "NOVEMBRE 2026")
        let year = try XCTUnwrap(RecapWindows.year(2026, calendar: calendar))
        XCTAssertEqual(RecapTextBuilder.periodTitle(year, localeCode: "en", calendar: calendar), "My 2026")
    }

    func testHookLinesFollowThePeriod() throws {
        let week = try XCTUnwrap(RecapWindows.week(startingOn: day(2026, 12, 14), calendar: calendar))
        XCTAssertEqual(RecapTextBuilder.hookLines(week, localeCode: "en"),
                       ["I thought I barely moved this week", "so TrackMe mapped every km"])
        let year = try XCTUnwrap(RecapWindows.year(2026, calendar: calendar))
        XCTAssertEqual(RecapTextBuilder.hookLines(year, localeCode: "en").first, "I thought I barely travelled in 2026")
    }

    func testOutroStatsLeaveOutZeroCounts() {
        XCTAssertEqual(RecapTextBuilder.outroStats(trips: 5, cities: 2, countries: 1, localeCode: "en"), "5 trips · 2 cities · 1 countries")
        XCTAssertEqual(RecapTextBuilder.outroStats(trips: 5, cities: 2, countries: 0, localeCode: "en"), "5 trips · 2 cities")
        XCTAssertEqual(RecapTextBuilder.outroStats(trips: 5, cities: 0, countries: 0, localeCode: "en"), "5 trips")
    }

    func testThePersonaMixIsTheThreeCommonestThenThePersonasOrder() {
        let mix = RecapTextBuilder.personaMix([.carDrive: 1, .cycling: 3, .walk: 2, .run: 2], localeCode: "en")
        XCTAssertEqual(mix, "3 Cycling · 2 Walk · 2 Run", "ties go by RidePersona order: walk before run")
        XCTAssertEqual(RecapTextBuilder.personaMix([:], localeCode: "en"), "")
    }

    func testTheOutroEndsWithTheCreditAndShowsMoreTripsOnlyWhenSomeAreLeftOut() throws {
        let month = try XCTUnwrap(RecapWindows.month(startingOn: day(2026, 11, 1), calendar: calendar))
        let full = RecapTextBuilder.text(window: month, summary: summary(trips: 12, omitted: 2, personas: [.cycling: 10]),
                                         cities: 0, countries: 0, unit: .imperial, localeCode: "en", calendar: calendar)
        XCTAssertEqual(full.outroLines, ["12 trips", "+2 more trips", "10 Cycling", "Mapped with TrackMe · trackme.shvms.in"])
        XCTAssertEqual(full.kmUnit, "mi")
        XCTAssertEqual(full.attribution, "Apple Maps")
        XCTAssertEqual(full.period, "NOVEMBER 2026")

        let none = RecapTextBuilder.text(window: month, summary: summary(trips: 3), cities: 1, countries: 1,
                                         unit: .metric, localeCode: "en", calendar: calendar)
        XCTAssertEqual(none.outroLines, ["3 trips · 1 cities · 1 countries", "Mapped with TrackMe · trackme.shvms.in"])
        XCTAssertEqual(none.kmUnit, "km")
    }

    func testEveryLanguageFillsEveryLine() throws {
        let year = try XCTUnwrap(RecapWindows.year(2026, calendar: calendar))
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            let text = RecapTextBuilder.text(window: year, summary: summary(trips: 4, omitted: 1, personas: [.walk: 4]),
                                             cities: 2, countries: 1, unit: .metric, localeCode: code, calendar: calendar)
            XCTAssertFalse(text.period.isEmpty, code)
            XCTAssertTrue(text.period.contains("2026") && !text.period.contains("2,026"), "\(code): \(text.period)")
            XCTAssertTrue(text.hookLines.allSatisfy { !$0.isEmpty }, code)
            XCTAssertTrue(text.outroLines.allSatisfy { !$0.isEmpty && !$0.contains("%") }, "\(code): \(text.outroLines)")
        }
    }
}
