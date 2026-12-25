import Foundation

/// TASK-470 (SCOPE_1.9.8 §6): what Classic Home's cards say, in the design canvas's order.
///
/// Built from what Home already has (the dashboard summary and the World catalog, whose levels are
/// today's Moving thresholds), so it needs no new text: numbers and dates come out formatted for
/// the app language, level names are today's, and the view adds its labels through TASK-460.
struct ClassicHomeCards: Equatable {
    enum Card: Equatable {
        case thisWeek
        case level
        /// Only once there's a trip.
        case lastTrip
        /// Only while a recap is ready (and `rx_recap` is on).
        case recap
        /// `rx_live_ride` on: one Live ride card with Share.
        case liveRide
        /// `rx_live_ride` off: today's Ride together and Live sharing cards, so nothing goes (§14).
        case liveShareAndGroups
    }

    struct ThisWeek: Equatable {
        /// "Mon 21 – Sun 27 Dec", in the app language.
        let dateRange: String
        /// "2/3": trips against the weekly goal, the same ring as the Gamified HUD.
        let ringText: String
        let ringFraction: Double
        let trips: String
        /// Today's dashboard duration: "1h 42m".
        let moving: String
        /// "24.6" beside `distanceUnit`.
        let distance: String
        let distanceUnit: String
    }

    struct Level: Equatable {
        let current: String
        /// Nil at the top level.
        let next: String?
        /// "164 / 600", minutes so far and the next level's threshold; just "9,450" at the top.
        let minutes: String
        let fraction: Double
    }

    let order: [Card]
    let thisWeek: ThisWeek
    let level: Level

    static func make(gamificationMillis: Int64, week: WorldWeekNumbers, weekStart: Date, hasLastTrip: Bool,
                     recapReady: Bool, liveRideOn: Bool, unit: UnitSystem, catalog: WorldCatalog,
                     localeCode: String? = nil) -> ClassicHomeCards {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        let locale = Locale(identifier: code)
        let numbers = NumberFormatter()
        numbers.locale = locale
        numbers.numberStyle = .decimal
        numbers.maximumFractionDigits = 0
        func number(_ value: Int) -> String { numbers.string(from: NSNumber(value: value)) ?? "\(value)" }

        let minutes = Double(max(0, gamificationMillis) / 60_000)
        let content = WorldHudContent(progress: catalog.progress(atMinutes: minutes), catalog: catalog,
                                      weekDone: week.trips, weekGoal: catalog.weeklyGoal.default, localeCode: code)

        let levels = catalog.levels.sorted { $0.minMinutes < $1.minMinutes }
        let current = levels.last { $0.minMinutes <= minutes } ?? levels.first
        let next = current.flatMap { current in levels.first { $0.minMinutes > current.minMinutes } }
        let level = Level(
            current: content.levelName,
            next: next.flatMap { WorldStrings.text("gamificationLevel\($0.level)", localeCode: code) },
            minutes: next.map { "\(number(Int(minutes))) / \(number(Int($0.minMinutes)))" } ?? number(Int(minutes)),
            fraction: content.levelFraction
        )

        let range = DateIntervalFormatter()
        range.locale = locale
        range.dateTemplate = "EEEdMMM"
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        range.calendar = calendar
        let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let thisWeek = ThisWeek(
            dateRange: range.string(from: weekStart, to: weekEnd),
            ringText: content.weekRingText,
            ringFraction: content.weekGoal > 0 ? min(Double(content.weekDone) / Double(content.weekGoal), 1) : 0,
            trips: number(max(0, week.trips)),
            moving: dashboardDuration(week.activeMillis),
            distance: UnitFormatter.distanceValue(meters: max(0, week.distanceMeters), unit: unit, decimals: 1),
            distanceUnit: UnitFormatter.distanceUnitLabel(unit)
        )

        var order: [Card] = [.thisWeek, .level]
        if hasLastTrip { order.append(.lastTrip) }
        if recapReady { order.append(.recap) }
        order.append(liveRideOn ? .liveRide : .liveShareAndGroups)
        return ClassicHomeCards(order: order, thisWeek: thisWeek, level: level)
    }
}
