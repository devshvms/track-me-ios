import XCTest
@testable import track_me_ios

/// TASK-470 (iOS): what Classic Home's cards say (SCOPE_1.9.8 §6, the design canvas).
@MainActor
final class ClassicHomeCardsTests: XCTestCase {
    private func cards(minutes: Int = 164, trips: Int = 2, hasLastTrip: Bool = true, recapReady: Bool = false,
                       liveRideOn: Bool = false, unit: UnitSystem = .metric, localeCode: String = "en") throws -> ClassicHomeCards {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 21)))
        return ClassicHomeCards.make(
            gamificationMillis: Int64(minutes) * 60_000,
            week: WorldWeekNumbers(trips: trips, distanceMeters: 24_640, activeMillis: (60 + 42) * 60_000),
            weekStart: monday, hasLastTrip: hasLastTrip, recapReady: recapReady, liveRideOn: liveRideOn,
            unit: unit, catalog: try WorldCatalog.bundled(), localeCode: localeCode
        )
    }

    func testCardsFollowTheCanvasOrder() throws {
        XCTAssertEqual(try cards().order, [.thisWeek, .level, .lastTrip, .liveShareAndGroups])
        XCTAssertEqual(try cards(recapReady: true, liveRideOn: true).order, [.thisWeek, .level, .lastTrip, .recap, .liveRide])
        XCTAssertEqual(try cards(hasLastTrip: false).order, [.thisWeek, .level, .liveShareAndGroups],
                       "no Last trip card before the first trip")
    }

    func testLiveRideOffKeepsTodaysLiveShareAndGroupsCards() throws {
        XCTAssertTrue(try cards(liveRideOn: false).order.contains(.liveShareAndGroups))
        XCTAssertFalse(try cards(liveRideOn: false).order.contains(.liveRide))
    }

    func testThisWeekShowsTheRingTripsMovingTimeAndDistance() throws {
        let week = try cards().thisWeek
        XCTAssertEqual(week.ringText, "2/3")
        XCTAssertEqual(week.ringFraction, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(week.trips, "2")
        XCTAssertEqual(week.moving, dashboardDuration((60 + 42) * 60_000))
        XCTAssertEqual(week.distance, UnitFormatter.distanceValue(meters: 24_640, unit: .metric, decimals: 1))
        XCTAssertEqual(week.distanceUnit, "km")
        XCTAssertEqual(try cards(trips: 5).thisWeek.ringFraction, 1, "a full ring past the goal")
        XCTAssertEqual(try cards(unit: .imperial).thisWeek.distanceUnit, "mi")
    }

    func testTheWeekRunsMondayToSundayInTheAppLanguage() throws {
        let range = try cards().thisWeek.dateRange
        for part in ["Mon", "21", "Sun", "27", "Dec"] {
            XCTAssertTrue(range.contains(part), "\(part) in \(range)")
        }
        XCTAssertFalse(try cards(localeCode: "de").thisWeek.dateRange.contains("Dec"), "German says Dez.")
    }

    func testLevelShowsWhereYouAreAndTheNextLevel() throws {
        // The catalog's levels are today's thresholds: Moving from 120 min, Regular from 600.
        let level = try cards(minutes: 164).level
        XCTAssertEqual(level.current, WorldStrings.text("gamificationLevel2", localeCode: "en"))
        XCTAssertEqual(level.next, WorldStrings.text("gamificationLevel3", localeCode: "en"))
        XCTAssertEqual(level.minutes, "164 / 600")
        XCTAssertEqual(level.fraction, (164.0 - 120) / (600 - 120), accuracy: 0.0001)
    }

    func testTheTopLevelHasNoNext() throws {
        let level = try cards(minutes: 9_450).level
        XCTAssertEqual(level.current, WorldStrings.text("gamificationLevel6", localeCode: "en"))
        XCTAssertNil(level.next)
        XCTAssertEqual(level.minutes, "9,450")
        XCTAssertEqual(level.fraction, 1)
    }
}
