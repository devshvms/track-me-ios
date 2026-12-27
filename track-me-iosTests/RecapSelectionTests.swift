import XCTest
@testable import track_me_ios

/// TASK-465: which recap is ready when, and which trips go in (SCOPE_1.9.8 §13).
@MainActor
final class RecapSelectionTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testFlagIsFailClosed() {
        XCTAssertEqual(FeatureFlag.rxRecap.key, "rx_recap")
        XCTAssertFalse(FeatureFlag.rxRecap.bakedInDefault)
    }

    func testWeekIsTheLastFullWeekFromMondayNine() throws {
        // Mon 28 Dec 2026, 08:59: last week's recap isn't ready yet, so the one before shows.
        let early = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 28, 8, 59), calendar: calendar))
        XCTAssertEqual(early.key, "2026-W51")
        XCTAssertEqual(early.start, at(2026, 12, 14, 0))
        XCTAssertEqual(early.end, at(2026, 12, 21, 0))
        // 09:00: Mon 21 – Sun 27 Dec is ready.
        let ready = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 28, 9, 0), calendar: calendar))
        XCTAssertEqual(ready.key, "2026-W52")
        XCTAssertEqual(ready.start, at(2026, 12, 21, 0))
        XCTAssertEqual(ready.end, at(2026, 12, 28, 0))
        XCTAssertFalse(ready.contains(at(2026, 12, 28, 0)), "end is exclusive")
        // Sunday night still shows the previous full week.
        XCTAssertEqual(RecapWindows.latestReady(.week, now: at(2027, 1, 3, 23), calendar: calendar)?.key, "2026-W52")
        // ISO week-year: the week of Mon 28 Dec 2026 is 2026-W53.
        XCTAssertEqual(RecapWindows.latestReady(.week, now: at(2027, 1, 4, 10), calendar: calendar)?.key, "2026-W53")
    }

    func testMonthIsTheLastFullMonthFromTheFirst() throws {
        let window = try XCTUnwrap(RecapWindows.latestReady(.month, now: at(2027, 1, 1, 0, 1), calendar: calendar))
        XCTAssertEqual(window.key, "2026-12")
        XCTAssertEqual(window.start, at(2026, 12, 1, 0))
        XCTAssertEqual(window.end, at(2027, 1, 1, 0))
        XCTAssertEqual(RecapWindows.latestReady(.month, now: at(2026, 12, 24), calendar: calendar)?.key, "2026-11")
    }

    func testYearShowsFromLaunchUntilJanuaryThenEveryDecember31() {
        XCTAssertEqual(RecapWindows.latestReady(.year, now: at(2026, 12, 29), calendar: calendar)?.key, "2026",
                       "launch year: from launch")
        XCTAssertEqual(RecapWindows.latestReady(.year, now: at(2027, 1, 31, 23), calendar: calendar)?.key, "2026")
        XCTAssertNil(RecapWindows.latestReady(.year, now: at(2027, 2, 1, 0), calendar: calendar))
        XCTAssertNil(RecapWindows.latestReady(.year, now: at(2027, 12, 30), calendar: calendar))
        XCTAssertEqual(RecapWindows.latestReady(.year, now: at(2027, 12, 31, 0), calendar: calendar)?.key, "2027")
        XCTAssertEqual(RecapPeriod.year.utmCampaign, "recap_year")
        XCTAssertEqual(RecapPeriod.allCases.map(\.maxTrips), [7, 10, 12])
    }

    private func trip(_ day: Int, km: Double, _ persona: RidePersona, hour: Int = 8) -> RecapTripCandidate {
        RecapTripCandidate(id: UUID(), startedAt: at(2026, 12, day, hour), distanceMeters: km * 1_000, persona: persona)
    }

    func testBelowTwoTripsOrFiveKmThereIsNoVideo() throws {
        let window = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 28, 10), calendar: calendar))
        let one = RecapTripSelector.select(window: window, candidates: [trip(22, km: 40, .carDrive)])
        XCTAssertFalse(one.isEligible)
        XCTAssertTrue(one.trips.isEmpty)
        let short = RecapTripSelector.select(window: window, candidates: [trip(22, km: 2, .walk), trip(23, km: 2.9, .walk)])
        XCTAssertFalse(short.isEligible, "4.9 km")
        XCTAssertEqual(short.totalTrips, 2)
        let enough = RecapTripSelector.select(window: window, candidates: [trip(22, km: 2, .walk), trip(23, km: 3, .walk)])
        XCTAssertTrue(enough.isEligible)
    }

    func testTheLongestOfEachActivityGoesInFirstThenTheLongestRestUpToTheCap() throws {
        let window = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 28, 10), calendar: calendar))
        let walk = trip(21, km: 1.2, .walk)
        let cars = (0..<7).map { trip(22 + $0 % 6, km: Double(30 + $0), .carDrive, hour: 8 + $0) }
        let outside = trip(28, km: 500, .carDrive)
        let selection = RecapTripSelector.select(window: window, candidates: cars + [walk, outside])
        XCTAssertTrue(selection.isEligible)
        XCTAssertEqual(selection.totalTrips, 8, "the trip on Mon 28 is next week's")
        XCTAssertEqual(selection.trips.count, 7)
        XCTAssertEqual(selection.omittedTrips, 1)
        XCTAssertTrue(selection.trips.contains { $0.candidate == walk }, "the only walk makes it in")
        XCTAssertFalse(selection.trips.contains { $0.candidate == cars[0] }, "the shortest car drops")
        XCTAssertEqual(selection.trips.map(\.candidate.startedAt), selection.trips.map(\.candidate.startedAt).sorted())
        let ranks = Dictionary(uniqueKeysWithValues: selection.trips.map { ($0.candidate.id, $0.importanceRank) })
        XCTAssertEqual(ranks[cars[6].id], 0, "the longest leader first")
        XCTAssertEqual(ranks[walk.id], 1, "then the other activity's leader")
        XCTAssertEqual(Set(ranks.values), Set(0..<7))
        XCTAssertEqual(selection.personaCounts[.carDrive], 7)
        XCTAssertEqual(selection.personaCounts[.walk], 1)
    }
}
