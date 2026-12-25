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

    /// The next reminder to hand the phone, scheduled ahead (Product, 25 Dec 19:16: "schedule it
    /// ahead for the next due time … and recompute after every ride, import or delete, and on app
    /// open").
    ///
    /// iOS has no daily background check like Android's worker, so the phone gets one dated
    /// notification instead. The day is found by asking `duePeriod` at 09:00 local on each coming
    /// day, so the two can never disagree about which recap a day announces. A recap that is due
    /// today and not yet announced fires now.
    ///
    /// `isEligible` sees the trips recorded so far. A period with no trips yet (or below §13's
    /// floor) schedules nothing, and the next ride's recompute schedules it once it qualifies.
    static func nextFire(
        after now: Date,
        calendar base: Calendar = .current,
        remindersEnabled: Bool,
        lastNotifiedKey: (RecapPeriod) -> String?,
        isEligible: (RecapWindow) -> Bool,
        allowsFireAt: (Date) -> Bool = { _ in true },
        horizonDays: Int = 32
    ) -> (window: RecapWindow, fireAt: Date)? {
        guard remindersEnabled else { return nil }
        if allowsFireAt(now),
           let window = duePeriod(now: now, calendar: base, remindersEnabled: true,
                                  lastNotifiedKey: lastNotifiedKey, isEligible: isEligible) {
            return (window, now)
        }
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = base.timeZone
        let today = calendar.startOfDay(for: now)
        for offset in 0...horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fireAt = calendar.date(bySettingHour: readyHour, minute: 0, second: 0, of: day),
                  fireAt > now,
                  allowsFireAt(fireAt),
                  let window = duePeriod(now: fireAt, calendar: calendar, remindersEnabled: true,
                                         lastNotifiedKey: lastNotifiedKey, isEligible: isEligible)
            else { continue }
            return (window, fireAt)
        }
        return nil
    }

    /// May a reminder go out at `fireAt`? Android sends it only when no Class C notice is due
    /// that day, and Product kept that for iOS (25 Dec 19:16: "take the budget slot only when the
    /// weekly recap notice doesn't"):
    /// - A Monday whose finished week had a trip belongs to the weekly recap notice
    ///   (`WeeklyRecapNotice.shouldNotify` needs only that). If the notice has already gone out,
    ///   the budget below refuses the day anyway.
    /// - Otherwise the one-a-week proactive budget must allow `fireAt`.
    ///
    /// Refused days are skipped by `nextFire`, and a later day gets its turn, as Android's daily
    /// check would give it.
    @MainActor
    static func allowsFire(
        at fireAt: Date,
        calendar base: Calendar = .current,
        lastProactiveSentAtMillis: Int64?,
        tripsInWeek: (RecapWindow) -> Int
    ) -> Bool {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = base.timeZone
        if calendar.component(.weekday, from: fireAt) == 2,
           let finishedWeek = RecapWindows.latestReady(.week, now: fireAt, calendar: calendar),
           tripsInWeek(finishedWeek) > 0 {
            return false
        }
        return NotificationBudget.allows(
            .proactive,
            nowMillis: Int64(fireAt.timeIntervalSince1970 * 1000),
            lastProactiveSentAtMillis: lastProactiveSentAtMillis
        )
    }
}
