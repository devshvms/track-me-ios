import Foundation

/// The recap's words (SCOPE_1.9.8 §13): the period title, the two hook lines, the outro and the
/// map attribution. The twin of Android #87's `RecapVideoPipeline.buildRecapText`. Cities and
/// countries come from the place lookup; the totals from `RecapHistoryEntry.summary`, so the
/// video says what the still summary said.
@MainActor
enum RecapTextBuilder {
    /// The recap's maps are MapKit snapshots, credited as on the share cards.
    static let attribution = "Apple Maps"

    /// "Week · 14 Dec–20 Dec", "NOVEMBER 2026" or "My 2026", in the app's language.
    static func periodTitle(_ window: RecapWindow, localeCode: String, calendar: Calendar = .current) -> String {
        let locale = Locale(identifier: localeCode)
        func format(_ date: Date, _ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        switch window.period {
        case .week:
            // The window's end is exclusive (next Monday 00:00); the title names the Sunday.
            let lastDay = window.end.addingTimeInterval(-1)
            let week = RecapStrings.text("recapPeriodWeek", localeCode: localeCode) ?? "Week"
            return "\(week) · \(format(window.start, "d MMM"))–\(format(lastDay, "d MMM"))"
        case .month:
            return format(window.start, "LLLL yyyy").uppercased(with: locale)
        case .year:
            let year = Int(window.key) ?? RecapWindows.launchYear
            return RecapStrings.format("recapPeriodYear", localeCode: localeCode, year) ?? "My \(year)"
        }
    }

    static func hookLines(_ window: RecapWindow, localeCode: String) -> [String] {
        let first: String?
        switch window.period {
        case .week: first = RecapStrings.text("recapHookLineOneWeek", localeCode: localeCode)
        case .month: first = RecapStrings.text("recapHookLineOneMonth", localeCode: localeCode)
        case .year:
            first = RecapStrings.format("recapHookLineOneYear", localeCode: localeCode, Int(window.key) ?? RecapWindows.launchYear)
        }
        return [first ?? "", RecapStrings.text("recapHookLineTwo", localeCode: localeCode) ?? ""]
    }

    /// "5 trips · 2 cities · 1 countries", leaving out a count of 0, as Android does.
    static func outroStats(trips: Int, cities: Int, countries: Int, localeCode: String) -> String {
        if cities > 0 && countries > 0 {
            return RecapStrings.format("recapOutroStats", localeCode: localeCode, trips, cities, countries) ?? ""
        }
        var parts = [RecapStrings.format("recapOutroTripsCount", localeCode: localeCode, trips) ?? ""]
        if cities > 0 { parts.append(RecapStrings.format("recapOutroCitiesCount", localeCode: localeCode, cities) ?? "") }
        if countries > 0 { parts.append(RecapStrings.format("recapOutroCountriesCount", localeCode: localeCode, countries) ?? "") }
        return parts.joined(separator: " · ")
    }

    /// The three commonest activities, "3 Cycling · 2 Walk": by count, then in the personas' order.
    static func personaMix(_ counts: [RidePersona: Int], localeCode: String) -> String {
        let order = Dictionary(uniqueKeysWithValues: RidePersona.allCases.enumerated().map { ($1, $0) })
        return counts.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : (order[$0.key] ?? 0) < (order[$1.key] ?? 0) }
            .prefix(3)
            .map { "\($0.value) \(LocalizationHelper.localized($0.key.displayName, localeCode: localeCode))" }
            .joined(separator: " · ")
    }

    static func text(window: RecapWindow, summary: RecapHistoryEntry.Summary, cities: Int, countries: Int,
                     unit: UnitSystem, localeCode: String, calendar: Calendar = .current) -> RecapText {
        var outro = [outroStats(trips: summary.tripCount, cities: cities, countries: countries, localeCode: localeCode)]
        if summary.omittedTrips > 0 {
            outro.append(RecapStrings.format("recapOutroMoreTrips", localeCode: localeCode, summary.omittedTrips) ?? "")
        }
        let mix = personaMix(summary.personaCounts, localeCode: localeCode)
        if !mix.isEmpty { outro.append(mix) }
        outro.append(RecapStrings.text("recapMappedWith", localeCode: localeCode) ?? "")
        return RecapText(period: periodTitle(window, localeCode: localeCode, calendar: calendar),
                         hookLines: hookLines(window, localeCode: localeCode),
                         kmUnit: UnitFormatter.distanceUnitLabel(unit),
                         outroLines: outro,
                         attribution: attribution)
    }
}
