import Foundation

/// TASK-470 (SCOPE_1.9.8 §6): What Classic Home's cards say and how they order, matching Android
/// `ClassicHomeCards` (#91) and the design canvas.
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
        let tripsCount: Int
        let goalCount: Int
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
    let lastTripDate: String?

    static func weekStartDate(fromEpochDay epochDay: Int, timeZone: TimeZone = .current) -> Date {
        HomeCalendar.date(fromEpochDay: epochDay, timeZone: timeZone)
    }

    static func formatTripDate(
        _ date: Date,
        localeCode: String? = nil,
        referenceYear: Int? = nil,
        calendar baseCalendar: Calendar = .current
    ) -> String {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        let locale = Locale(identifier: code)
        var calendar = baseCalendar
        calendar.locale = locale
        let yearNow = referenceYear ?? calendar.component(.year, from: Date())
        let tripYear = calendar.component(.year, from: date)

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(tripYear == yearNow ? "EEEMMMd" : "yEEEMMMd")
        return formatter.string(from: date)
    }

    /// "Mon, Dec 21 – Sun, Dec 27": the week's dates, with the year only when it isn't this one.
    /// The This week card and the This week sheet both show it.
    static func weekDateRange(weekStart: Date, localeCode: String? = nil, referenceYear: Int? = nil,
                              calendar baseCalendar: Calendar = .current) -> String {
        let locale = Locale(identifier: localeCode ?? LocalizationHelper.selectedLanguageCode)
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        calendar.timeZone = baseCalendar.timeZone
        let weekEnd = calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let refYear = referenceYear ?? calendar.component(.year, from: weekStart)
        let includeYear = calendar.component(.year, from: weekStart) != refYear
            || calendar.component(.year, from: weekEnd) != refYear

        let range = DateIntervalFormatter()
        range.locale = locale
        range.calendar = calendar
        range.timeZone = calendar.timeZone
        range.dateTemplate = includeYear ? "yEEEMMMd" : "EEEdMMM"
        return range.string(from: weekStart, to: weekEnd)
    }

    static func make(
        gamificationMillis: Int64,
        week: WorldWeekNumbers,
        weekStart: Date,
        weekGoal: Int? = nil,
        lastTripStartedAt: Date? = nil,
        hasLastTrip: Bool,
        recapReady: Bool,
        liveRideOn: Bool,
        unit: UnitSystem,
        catalog: WorldCatalog,
        localeCode: String? = nil,
        referenceYear: Int? = nil,
        calendar baseCalendar: Calendar = .current
    ) -> ClassicHomeCards {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        let locale = Locale(identifier: code)
        let numbers = NumberFormatter()
        numbers.locale = locale
        numbers.numberStyle = .decimal
        numbers.maximumFractionDigits = 0
        func number(_ value: Int) -> String { numbers.string(from: NSNumber(value: value)) ?? "\(value)" }

        let goal = min(
            max(weekGoal ?? catalog.weeklyGoal.default, catalog.weeklyGoal.min),
            catalog.weeklyGoal.max
        )
        let minutes = Double(max(0, gamificationMillis) / 60_000)
        let content = WorldHudContent(
            progress: catalog.progress(atMinutes: minutes),
            catalog: catalog,
            weekDone: week.trips,
            weekGoal: goal,
            localeCode: code
        )

        let levels = catalog.levels.sorted { $0.minMinutes < $1.minMinutes }
        let current = levels.last { $0.minMinutes <= minutes } ?? levels.first
        let next = current.flatMap { current in levels.first { $0.minMinutes > current.minMinutes } }
        let level = Level(
            current: content.levelName,
            next: next.flatMap { WorldStrings.text("gamificationLevel\($0.level)", localeCode: code) },
            minutes: next.map { "\(number(Int(minutes))) / \(number(Int($0.minMinutes)))" } ?? number(Int(minutes)),
            fraction: content.levelFraction
        )

        let safeTrips = max(0, week.trips)
        let thisWeek = ThisWeek(
            dateRange: weekDateRange(weekStart: weekStart, localeCode: code, referenceYear: referenceYear,
                                     calendar: baseCalendar),
            ringText: content.weekRingText,
            ringFraction: content.weekGoal > 0 ? min(Double(content.weekDone) / Double(content.weekGoal), 1) : 0,
            trips: number(safeTrips),
            tripsCount: safeTrips,
            goalCount: goal,
            moving: dashboardDuration(week.activeMillis),
            distance: UnitFormatter.distanceValue(meters: max(0, week.distanceMeters), unit: unit, decimals: 1),
            distanceUnit: UnitFormatter.distanceUnitLabel(unit)
        )

        var weekCalendar = Calendar(identifier: .gregorian)
        weekCalendar.timeZone = baseCalendar.timeZone
        let refYear = referenceYear ?? weekCalendar.component(.year, from: weekStart)
        let formattedLastTripDate = lastTripStartedAt.map {
            formatTripDate($0, localeCode: code, referenceYear: refYear, calendar: baseCalendar)
        }

        var order: [Card] = [.thisWeek, .level]
        if hasLastTrip { order.append(.lastTrip) }
        if recapReady { order.append(.recap) }
        order.append(liveRideOn ? .liveRide : .liveShareAndGroups)
        return ClassicHomeCards(
            order: order,
            thisWeek: thisWeek,
            level: level,
            lastTripDate: formattedLastTripDate
        )
    }
}
