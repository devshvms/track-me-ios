import Foundation

/// When the phone says a recap is ready (SCOPE_1.9.8 §13: "A notification from the phone when a
/// recap is ready. No server involved."). Pure, so it's tested without notifications. The exact
/// twin of Android's `RecapReminderSchedule` (#87), so both phones announce the same recap on the
/// same day:
/// - Week (Mon–Sun): Monday from 09:00 local.
/// - Month: the 1st from 09:00 local.
/// - Year: any day in January (the year just ended), and 31 Dec, from 09:00 local.
///
/// One reminder at most: the year first, then the month, then the week. A recap already announced
/// (its key in `lastNotifiedKey`) or below §13's floor (`isEligible`) is skipped, and the next
/// period gets its turn.
nonisolated enum RecapReminderSchedule {
    static let readyHour = 9

    static func duePeriod(
        now: Date,
        calendar base: Calendar = .current,
        remindersEnabled: Bool,
        lastNotifiedKey: (RecapPeriod) -> String?,
        isEligible: (RecapWindow) -> Bool
    ) -> RecapWindow? {
        guard remindersEnabled else { return nil }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = base.timeZone
        let parts = calendar.dateComponents([.hour, .weekday, .day, .month], from: now)
        guard let hour = parts.hour, hour >= readyHour,
              let weekday = parts.weekday, let day = parts.day, let month = parts.month else { return nil }

        for period in [RecapPeriod.year, .month, .week] {
            let isScheduleDay: Bool
            switch period {
            case .week: isScheduleDay = weekday == 2   // Monday, whatever the first day of the week
            case .month: isScheduleDay = day == 1
            case .year: isScheduleDay = month == 1 || (month == 12 && day == 31)
            }
            guard isScheduleDay,
                  let window = RecapWindows.latestReady(period, now: now, calendar: calendar),
                  lastNotifiedKey(period) != window.key else { continue }
            if isEligible(window) { return window }
        }
        return nil
    }
}
