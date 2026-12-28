import Foundation

/// What the This week sheet shows (build 142, Product 28 Dec, board `qa/1.9.8/canvas/WeekSheet.jpg`),
/// the same as Android's `WeekSummarySheet`: the week's dates, the ring, "2 of 3 trips done" with the
/// nudge, distance and moving time, then the weekly goal with − and + (1 to 7). One sheet opens from
/// both Homes; it replaces the 1 to 7 popup.
struct WeekSheetModel: Equatable {
    static let goalRange = ClassicHomeLayout.weeklyGoalRange

    let dateRange: String
    let done: Int
    let goal: Int
    /// "2/3", in the ring.
    let ringText: String
    let ringFraction: Double
    /// "2 of 3 trips done".
    let doneTitle: String
    /// The Classic card's nudge, capitalised: "One more trip completes this week".
    let nudge: String
    /// "24.6 km".
    let distance: String
    /// "1h 42m", as on both Homes.
    let moving: String
    /// "3 trips a week".
    let goalValue: String
    var canLower: Bool { goal > Self.goalRange.lowerBound }
    var canRaise: Bool { goal < Self.goalRange.upperBound }

    /// From the dashboard's current week, as both Homes have it; before the first load, an empty
    /// week starting this Monday (Monday-first whatever the region's first weekday).
    static func make(currentWeek: HomeWeeklyBucket?, goal: Int, unit: UnitSystem, now: Date = Date(),
                     calendar: Calendar = .current) -> WeekSheetModel {
        make(week: WorldWeekNumbers(trips: currentWeek?.activityCount ?? 0,
                                    distanceMeters: currentWeek?.distanceMeters ?? 0,
                                    activeMillis: currentWeek?.activeDurationMillis ?? 0),
             weekStart: ClassicHomeCards.weekStartDate(
                fromEpochDay: currentWeek?.weekStartEpochDay
                    ?? WeekKey.weekStartEpochDay(now, calendar: WeekKey.mondayAnchored(timeZone: calendar.timeZone)),
                timeZone: calendar.timeZone),
             goal: goal, unit: unit, calendar: calendar)
    }

    static func make(week: WorldWeekNumbers, weekStart: Date, goal: Int, unit: UnitSystem,
                     localeCode: String? = nil, referenceYear: Int? = nil,
                     calendar: Calendar = .current) -> WeekSheetModel {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        let locale = Locale(identifier: code)
        func text(_ key: String, _ arguments: CVarArg...) -> String {
            String(format: LocalizationHelper.localized(key, localeCode: code), locale: locale, arguments: arguments)
        }
        let safeGoal = min(max(goal, goalRange.lowerBound), goalRange.upperBound)
        let done = max(0, week.trips)
        let left = safeGoal - done
        let nudge: String
        if left <= 0 {
            nudge = text("homeWeekGoalDone")
        } else if left == 1 {
            nudge = text("homeWeekNudgeOne")
        } else {
            nudge = text("homeWeekNudgeOther", left)
        }
        return WeekSheetModel(
            dateRange: ClassicHomeCards.weekDateRange(weekStart: weekStart, localeCode: code,
                                                      referenceYear: referenceYear, calendar: calendar),
            done: done,
            goal: safeGoal,
            ringText: "\(done)/\(safeGoal)",
            ringFraction: min(Double(done) / Double(safeGoal), 1),
            doneTitle: text("weekSheetDone", done, safeGoal),
            nudge: nudge.prefix(1).uppercased(with: locale) + nudge.dropFirst(),
            distance: UnitFormatter.distance(meters: max(0, week.distanceMeters), unit: unit, decimals: 1),
            moving: dashboardDuration(week.activeMillis),
            goalValue: text(safeGoal == 1 ? "weekSheetGoalValueOne" : "weekSheetGoalValueOther", safeGoal)
        )
    }
}
