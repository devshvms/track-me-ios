import Foundation

/// The recap card at the top of History (SCOPE_1.9.8 §13, Entry points), as on Android #87.
nonisolated enum RecapHistoryEntry {
    /// History opens the recap on Month, as Android does. The sheet's picker changes it.
    static let openingPeriod: RecapPeriod = .month

    /// Shown with `rx_recap` on, outside selection mode, above a list that has trips.
    static func showsCard(flagOn: Bool, selecting: Bool, hasTrips: Bool) -> Bool {
        flagOn && !selecting && hasTrips
    }

    /// Only the rider's own trips count: no sample rides, nothing waiting to be deleted.
    static func candidate(id: UUID, startedAt: Date, distanceMeters: Double, persona: RidePersona,
                          isSample: Bool, pendingDelete: Bool) -> RecapTripCandidate? {
        guard !isSample, !pendingDelete else { return nil }
        return RecapTripCandidate(id: id, startedAt: startedAt, distanceMeters: distanceMeters, persona: persona)
    }

    /// The newest ready recap of `period` and its trips; nil when none is ready (the year is seasonal).
    static func selection(_ period: RecapPeriod, now: Date, candidates: [RecapTripCandidate],
                          calendar: Calendar = .current) -> RecapSelection? {
        RecapWindows.latestReady(period, now: now, calendar: calendar)
            .map { RecapTripSelector.select(window: $0, candidates: candidates) }
    }

    /// The periods the sheet's picker offers at `now`, in order.
    static func availablePeriods(now: Date, calendar: Calendar = .current) -> [RecapPeriod] {
        RecapPeriod.allCases.filter { RecapWindows.latestReady($0, now: now, calendar: calendar) != nil }
    }

    /// "Week", "Month" or "My 2026".
    static func periodLabel(_ window: RecapWindow, localeCode: String? = nil) -> String {
        switch window.period {
        case .week: return RecapStrings.text("recapPeriodWeek", localeCode: localeCode) ?? "Week"
        case .month: return RecapStrings.text("recapPeriodMonth", localeCode: localeCode) ?? "Month"
        case .year:
            let year = Int(window.key) ?? RecapWindows.launchYear
            return RecapStrings.format("recapPeriodYear", localeCode: localeCode, year) ?? "My \(year)"
        }
    }
}
