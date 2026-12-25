import XCTest
@testable import track_me_ios

@MainActor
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

final class RecapTripsIncludedTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func selection(_ trips: [RecapTripCandidate], omitted: Int = 0) -> RecapSelection {
        let window = RecapWindow(period: .month, key: "2026-11", start: start, end: start.addingTimeInterval(30 * 86_400))
        return RecapSelection(window: window,
                              trips: trips.enumerated().map { RecapSelection.Trip(candidate: $1, importanceRank: $0) },
                              totalTrips: trips.count + omitted,
                              totalMeters: trips.reduce(0) { $0 + $1.distanceMeters } + Double(omitted) * 10_000,
                              omittedTrips: omitted,
                              personaCounts: Dictionary(trips.map { ($0.persona, 1) }, uniquingKeysWith: +),
                              isEligible: true)
    }

    private func trip(_ km: Double, _ persona: RidePersona = .cycling) -> RecapTripCandidate {
        RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(km * 3_600), distanceMeters: km * 1_000, persona: persona)
    }

    func testWithEverythingTickedTheTotalsAreThePeriods() {
        let s = selection([trip(10), trip(20), trip(30, .run)], omitted: 1)
        let totals = RecapHistoryEntry.summary(s, included: RecapHistoryEntry.allIncluded(s))
        XCTAssertEqual(totals.tripCount, 4)
        XCTAssertEqual(totals.totalMeters, 70_000)
        XCTAssertEqual(totals.omittedTrips, 1)
        XCTAssertEqual(totals.personaCounts, s.personaCounts)
    }

    func testUntickingATripTakesItOutOfTheTotalsAsOnAndroid() {
        let walk = trip(10, .walk)
        let s = selection([walk, trip(20), trip(50)], omitted: 0)
        var included = RecapHistoryEntry.allIncluded(s)
        included.remove(walk.id)
        let totals = RecapHistoryEntry.summary(s, included: included)
        XCTAssertEqual(totals.tripCount, 2)
        XCTAssertEqual(totals.totalMeters, 70_000)
        XCTAssertNil(totals.personaCounts[.walk], "its persona goes when its count reaches 0")
        XCTAssertEqual(totals.personaCounts[.cycling], 2)
    }

    func testTripsTheTimelineOnlyCountsJoinTheMoreTripsLine() {
        let s = selection([trip(10), trip(20)], omitted: 3)
        XCTAssertEqual(RecapHistoryEntry.summary(s, included: RecapHistoryEntry.allIncluded(s), timelineCountedOnly: 2).omittedTrips, 5)
    }

    func testTheLastTickedTripStaysTicked() {
        let a = trip(10), b = trip(20)
        XCTAssertTrue(RecapHistoryEntry.canToggle(a.id, included: [a.id, b.id]))
        XCTAssertFalse(RecapHistoryEntry.canToggle(a.id, included: [a.id]))
        XCTAssertTrue(RecapHistoryEntry.canToggle(b.id, included: [a.id]), "ticking one back is always allowed")
    }

    func testTheChoiceShowsOnlyWithMoreThanOneTrip() {
        XCTAssertFalse(RecapHistoryEntry.showsTripChoices(selection([trip(10)])))
        XCTAssertTrue(RecapHistoryEntry.showsTripChoices(selection([trip(10), trip(20)])))
        XCTAssertEqual(RecapHistoryEntry.allIncluded(nil), [])
    }
}
