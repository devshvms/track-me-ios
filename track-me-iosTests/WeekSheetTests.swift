import SwiftUI
import XCTest
@testable import track_me_ios

/// Build 142 item 3 (Product 28 Dec, board `qa/1.9.8/canvas/WeekSheet.jpg`): the This week sheet
/// replaces the 1 to 7 popup on both Homes, with Android #122's words.
@MainActor
final class WeekSheetTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }

    private func monday() throws -> Date {
        try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 21)))
    }

    private let week = WorldWeekNumbers(trips: 2, distanceMeters: 24_640, activeMillis: 6_120_000)

    private func model(_ week: WorldWeekNumbers? = nil, goal: Int, localeCode: String = "en") throws -> WeekSheetModel {
        WeekSheetModel.make(week: week ?? self.week, weekStart: try monday(), goal: goal, unit: .metric,
                            localeCode: localeCode, referenceYear: 2026, calendar: utc)
    }

    func testTheSheetSaysTheWeekTheRingTheNudgeAndTheGoal() throws {
        let sheet = try model(goal: 3)
        XCTAssertEqual(sheet.ringText, "2/3")
        XCTAssertEqual(sheet.ringFraction, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(sheet.doneTitle, "2 of 3 trips done")
        XCTAssertEqual(sheet.nudge, "One more trip completes this week", "the card's nudge, capitalised")
        XCTAssertEqual(sheet.distance, UnitFormatter.distance(meters: 24_640, unit: .metric, decimals: 1))
        XCTAssertEqual(sheet.moving, dashboardDuration(6_120_000), "the same moving time as both Homes")
        XCTAssertEqual(sheet.goalValue, "3 trips a week")
        XCTAssertEqual(sheet.dateRange, ClassicHomeCards.weekDateRange(weekStart: try monday(), localeCode: "en",
                                                                         referenceYear: 2026, calendar: utc))
        XCTAssertTrue(sheet.dateRange.contains("21") && sheet.dateRange.contains("27"), sheet.dateRange)
        XCTAssertTrue(sheet.canLower)
        XCTAssertTrue(sheet.canRaise)
    }

    func testTheGoalStaysWithinOneToSevenAndTheNudgeFollowsIt() throws {
        let one = try model(goal: 1)
        XCTAssertEqual(one.goalValue, "1 trip a week")
        XCTAssertEqual(one.ringText, "2/1")
        XCTAssertEqual(one.ringFraction, 1)
        XCTAssertEqual(one.nudge, "This week’s goal is done")
        XCTAssertFalse(one.canLower, "no goal below 1")
        XCTAssertTrue(one.canRaise)

        let seven = try model(WorldWeekNumbers(trips: 0, distanceMeters: 0, activeMillis: 0), goal: 7)
        XCTAssertEqual(seven.ringText, "0/7")
        XCTAssertEqual(seven.ringFraction, 0)
        XCTAssertEqual(seven.nudge, "7 more trips complete this week")
        XCTAssertEqual(seven.doneTitle, "0 of 7 trips done")
        XCTAssertTrue(seven.canLower)
        XCTAssertFalse(seven.canRaise, "no goal above 7")

        XCTAssertEqual(try model(goal: 12).goal, 7)
        XCTAssertEqual(try model(goal: 0).goal, 1)
        XCTAssertEqual(WeekSheetModel.goalRange, ClassicHomeLayout.weeklyGoalRange)
    }

    func testOtherLanguagesUseTheApprovedWords() throws {
        XCTAssertEqual(try model(goal: 3, localeCode: "hi").doneTitle, "3 में से 2 यात्राएं पूरी")
        XCTAssertEqual(try model(goal: 3, localeCode: "ja").doneTitle, "3回中2回達成")
        XCTAssertEqual(try model(goal: 1, localeCode: "ja").goalValue, "週1回")
        XCTAssertEqual(try model(goal: 3, localeCode: "de").doneTitle, "2 von 3 Fahrten geschafft")
        XCTAssertEqual(try model(goal: 1, localeCode: "fr").goalValue, "1 trajet par semaine")
        XCTAssertEqual(try model(goal: 4, localeCode: "zh-Hans").goalValue, "每周 4 次")
        XCTAssertEqual(try model(goal: 3, localeCode: "es").nudge, "Un viaje más y completas la semana")
    }

    func testEveryStringOnTheSheetIsInAllSevenLanguages() {
        let languages = ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"]
        let keys = ["weekSheetDone", "weekSheetGoal", "weekSheetGoalAsk", "weekSheetGoalLess", "weekSheetGoalMore",
                    "weekSheetGoalValueOne", "weekSheetGoalValueOther", "homeWeekGoalDone", "homeWeekNudgeOne",
                    "homeWeekNudgeOther"]
        // Natural-language keys are their own English; the other six languages must translate them.
        let reused = ["This week", "Distance", "Moving time", "Done", "World: Your weekly goal resets every Monday."]
        for code in languages {
            for key in keys {
                XCTAssertNotEqual(LocalizationHelper.localized(key, localeCode: code), key, "\(key) in \(code)")
            }
            // French "Distance" is the English word.
            for key in reused where code != "en" && !(code == "fr" && key == "Distance") {
                XCTAssertNotEqual(LocalizationHelper.localized(key, localeCode: code), key, "\(key) in \(code)")
            }
            let done = LocalizationHelper.localized("weekSheetDone", localeCode: code)
            XCTAssertTrue(done.contains("%1$d") && done.contains("%2$d"), "weekSheetDone placeholders in \(code)")
        }
        XCTAssertEqual(LocalizationHelper.localized("World: Your weekly goal resets every Monday.", localeCode: "en"),
                       "Your weekly goal resets every Monday.")
    }

    func testTheDashboardWeekAndAnEmptyWeekBeforeTheFirstLoad() throws {
        let bucket = HomeWeeklyBucket(weekStartEpochDay: HomeCalendar.epochDay(for: try monday(), timeZone: utc.timeZone),
                                      activityCount: 2, distanceMeters: 24_640, activeDurationMillis: 6_120_000,
                                      distanceByPersona: [])
        let loaded = WeekSheetModel.make(currentWeek: bucket, goal: 3, unit: .metric, calendar: utc)
        XCTAssertEqual(loaded.done, 2)
        XCTAssertEqual(loaded.dateRange, ClassicHomeCards.weekDateRange(weekStart: try monday(), calendar: utc))

        // A Sunday, with a Sunday-first calendar (US): the empty week is still Monday to Sunday.
        var sundayFirst = utc
        sundayFirst.firstWeekday = 1
        let sunday = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 9)))
        let empty = WeekSheetModel.make(currentWeek: nil, goal: 3, unit: .metric, now: sunday, calendar: sundayFirst)
        XCTAssertEqual(empty.done, 0)
        XCTAssertEqual(empty.ringText, "0/3")
        XCTAssertEqual(empty.dateRange, loaded.dateRange, "this Monday to Sunday")
    }

    func testTheSheetRendersLightAndDark() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }
        let sheet = try model(goal: 3)
        for dark in [false, true] {
            let scene = WeekSummarySheet(model: sheet, dark: dark, onSelectGoal: { _ in }, onDone: {})
                .frame(width: 402)
                .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: scene)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertGreaterThan(image.size.height, 300)
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent(dark ? "ios_week_sheet_dark.png" : "ios_week_sheet_light.png"))
            }
        }
    }
}
