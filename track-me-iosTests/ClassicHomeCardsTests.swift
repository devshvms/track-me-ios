import XCTest
@testable import track_me_ios

/// TASK-470 (iOS): What Classic Home's cards say, locale dates, custom goal ring, and 7-language
/// catalog coverage (SCOPE_1.9.8 §6).
@MainActor
final class ClassicHomeCardsTests: XCTestCase {
    private func cards(
        minutes: Int = 164,
        trips: Int = 2,
        weekGoal: Int? = nil,
        lastTripStartedAt: Date? = nil,
        hasLastTrip: Bool = true,
        recapReady: Bool = false,
        liveRideOn: Bool = false,
        unit: UnitSystem = .metric,
        localeCode: String = "en",
        referenceYear: Int? = nil
    ) throws -> ClassicHomeCards {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 21)))
        return ClassicHomeCards.make(
            gamificationMillis: Int64(minutes) * 60_000,
            week: WorldWeekNumbers(trips: trips, distanceMeters: 24_640, activeMillis: (60 + 42) * 60_000),
            weekStart: monday,
            weekGoal: weekGoal,
            lastTripStartedAt: lastTripStartedAt,
            hasLastTrip: hasLastTrip,
            recapReady: recapReady,
            liveRideOn: liveRideOn,
            unit: unit,
            catalog: try WorldCatalog.bundled(),
            localeCode: localeCode,
            referenceYear: referenceYear,
            calendar: calendar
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

    func testWeeklyGoalIsClampedAndReflectedInRing() throws {
        let five = try cards(trips: 2, weekGoal: 5).thisWeek
        XCTAssertEqual(five.ringText, "2/5")
        XCTAssertEqual(five.goalCount, 5)
        XCTAssertEqual(five.ringFraction, 0.4, accuracy: 0.0001)
        XCTAssertEqual(try cards(trips: 2, weekGoal: 99).thisWeek.goalCount, 7)
        XCTAssertEqual(try cards(trips: 2, weekGoal: 0).thisWeek.goalCount, 1)
    }

    func testTheWeekRunsMondayToSundayInTheAppLanguage() throws {
        let range = try cards().thisWeek.dateRange
        for part in ["Mon", "21", "Sun", "27", "Dec"] {
            XCTAssertTrue(range.contains(part), "\(part) in \(range)")
        }
        XCTAssertFalse(try cards(localeCode: "de").thisWeek.dateRange.contains("Dec"), "German says Dez.")
    }

    func testDatesOmitCurrentYearAndIncludePriorYear() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let dec2026 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12)))
        let dec2025 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: 12, day: 20, hour: 12)))

        let currentYearCards = try cards(lastTripStartedAt: dec2026, localeCode: "en", referenceYear: 2026)
        let priorYearCards = try cards(lastTripStartedAt: dec2025, localeCode: "en", referenceYear: 2026)
        XCTAssertFalse(try XCTUnwrap(currentYearCards.lastTripDate).contains("2026"))
        XCTAssertTrue(try XCTUnwrap(priorYearCards.lastTripDate).contains("2025"))

        let crossYearWeek = try cards(referenceYear: 2025).thisWeek.dateRange
        XCTAssertTrue(crossYearWeek.contains("2026"), crossYearWeek)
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

    func testClassicHomeStringsTranslatedAcrossAllSevenLanguages() throws {
        let keys = [
            "Start",
            "Last trip",
            "Next: %1$@",
            "Recap ready",
            "Preview and share your trips as a short video",
            "Weekly goal: %1$d of %2$d trips",
            "Weekly goal",
            "Live ride",
            "Go live",
            "Manage live ride",
            "Share one link so people can watch or ride along.",
        ]
        let locales = ["de", "es", "fr", "hi", "ja", "zh-Hans"]
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("track-me-ios/Localizable.xcstrings")
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        )
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for locale in locales {
                let unit = (localizations[locale] as? [String: Any])?["stringUnit"] as? [String: Any]
                XCTAssertEqual(unit?["state"] as? String, "translated", "\(locale) \(key)")
                let value = unit?["value"] as? String ?? ""
                XCTAssertFalse(value.isEmpty, "\(locale) \(key)")
                if key.contains("%1$@") {
                    XCTAssertTrue(value.contains("%1$@"), "\(locale) \(key) placeholder")
                }
                if key.contains("%1$d") {
                    XCTAssertTrue(value.contains("%1$d") && value.contains("%2$d"), "\(locale) \(key) placeholders")
                }
            }
        }
    }
}
