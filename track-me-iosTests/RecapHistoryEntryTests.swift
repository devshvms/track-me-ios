import XCTest
@testable import track_me_ios

final class RecapHistoryEntryTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        c.firstWeekday = 2
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testTheCardShowsOnlyWithTheFlagOutsideSelectionAboveTrips() {
        XCTAssertTrue(RecapHistoryEntry.showsCard(flagOn: true, selecting: false, hasTrips: true))
        XCTAssertFalse(RecapHistoryEntry.showsCard(flagOn: false, selecting: false, hasTrips: true), "fail-closed flag")
        XCTAssertFalse(RecapHistoryEntry.showsCard(flagOn: true, selecting: true, hasTrips: true))
        XCTAssertFalse(RecapHistoryEntry.showsCard(flagOn: true, selecting: false, hasTrips: false))
        XCTAssertEqual(RecapHistoryEntry.openingPeriod, .month, "as Android #87")
    }

    func testSamplesAndPendingDeletesAreLeftOut() {
        let id = UUID(), at = date(2026, 12, 3)
        XCTAssertNotNil(RecapHistoryEntry.candidate(id: id, startedAt: at, distanceMeters: 4_000, persona: .walk,
                                                    isSample: false, pendingDelete: false))
        XCTAssertNil(RecapHistoryEntry.candidate(id: id, startedAt: at, distanceMeters: 4_000, persona: .walk,
                                                 isSample: true, pendingDelete: false))
        XCTAssertNil(RecapHistoryEntry.candidate(id: id, startedAt: at, distanceMeters: 4_000, persona: .walk,
                                                 isSample: false, pendingDelete: true))
    }

    func testTheMonthRecapCoversLastMonthsTripsOnly() throws {
        let trips = [
            RecapTripCandidate(id: UUID(), startedAt: date(2026, 11, 2), distanceMeters: 3_000, persona: .walk),
            RecapTripCandidate(id: UUID(), startedAt: date(2026, 11, 20), distanceMeters: 9_000, persona: .run),
            RecapTripCandidate(id: UUID(), startedAt: date(2026, 12, 1), distanceMeters: 20_000, persona: .cycling),
        ]
        let selection = try XCTUnwrap(RecapHistoryEntry.selection(.month, now: date(2026, 12, 25), candidates: trips,
                                                                  calendar: calendar))
        XCTAssertEqual(selection.totalTrips, 2)
        XCTAssertEqual(selection.totalMeters, 12_000)
        XCTAssertTrue(selection.isEligible)
        XCTAssertEqual(RecapHistoryEntry.periodLabel(selection.window, localeCode: "en"), "Month")
    }

    func testBelowTheFloorThereIsNoVideo() throws {
        let trips = [RecapTripCandidate(id: UUID(), startedAt: date(2026, 11, 2), distanceMeters: 30_000, persona: .carDrive)]
        let selection = try XCTUnwrap(RecapHistoryEntry.selection(.month, now: date(2026, 12, 25), candidates: trips,
                                                                  calendar: calendar))
        XCTAssertFalse(selection.isEligible, "one trip is below the 2-trip floor")
    }

    func testTheYearIsOfferedInDecemberAndLabelledMy2026() throws {
        let now = date(2026, 12, 25)
        XCTAssertEqual(RecapHistoryEntry.availablePeriods(now: now, calendar: calendar), [.week, .month, .year])
        let window = try XCTUnwrap(RecapWindows.latestReady(.year, now: now, calendar: calendar))
        XCTAssertEqual(RecapHistoryEntry.periodLabel(window, localeCode: "en"), "My 2026")
        XCTAssertEqual(RecapHistoryEntry.periodLabel(window, localeCode: "de").contains("2026"), true)
        XCTAssertFalse(RecapHistoryEntry.periodLabel(window, localeCode: "en").contains("2,026"))
    }
}
