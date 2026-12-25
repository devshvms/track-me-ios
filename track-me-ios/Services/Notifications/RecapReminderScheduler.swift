import Foundation
import SwiftData
import UserNotifications

/// TASK-465 (iOS), SCOPE_1.9.8 §13: the phone's "your recap is ready" notification, scheduled
/// ahead (Product, 25 Dec 19:16).
///
/// Android checks once a day in `ProactiveNotificationWorker`. iOS has no such check, so every
/// `WeeklyRecapScheduler.refresh()` (launch, foreground, ride end, recovery, onboarding) settles a
/// reminder that already fired, cancels the pending one and hands the phone the next one from
/// `RecapReminderSchedule`. It runs after the weekly recap notice, which outranks it.
enum RecapReminderScheduler {
    static let identifier = "trackme.recap.video"
    static let periodKey = "recap_period"
    static let windowKey = "recap_window"

    struct Message: Equatable {
        let title: String
        let body: String
    }

    /// One title per period (Product, 25 Dec 21:17): "Your weekly recap is ready", the month's
    /// stand-alone name in the app's language, or the year's digits (never "2,026"). The body is
    /// Android's: the trip count and distance.
    static func message(for selection: RecapSelection, unit: UnitSystem, localeCode: String? = nil,
                        calendar: Calendar = .current) -> Message {
        let window = selection.window
        let title: String
        switch window.period {
        case .week:
            title = RecapStrings.text("recapNotifTitleWeek", localeCode: localeCode) ?? "Your weekly recap is ready"
        case .month:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: localeCode ?? LocalizationHelper.selectedLanguageCode)
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "LLLL"
            let month = formatter.string(from: window.start)
            title = RecapStrings.format("recapNotifTitleMonth", localeCode: localeCode, month) ?? "Your \(month) recap is ready"
        case .year:
            let year = String(Int(window.key) ?? RecapWindows.launchYear)
            title = RecapStrings.format("recapNotifTitleYear", localeCode: localeCode, year) ?? "Your \(year) recap is ready"
        }
        let distance = UnitFormatter.distance(meters: selection.totalMeters, unit: unit)
        return Message(
            title: title,
            body: RecapStrings.format("recapNotifBody", localeCode: localeCode, selection.totalTrips, distance)
                ?? "\(selection.totalTrips) trips mapped · \(distance). Tap to preview and share."
        )
    }

    /// The recap's trips as History's sheet counts them: a joined activity once, samples and
    /// deleted trips never. Only the fields the count needs are fetched (no route polylines).
    static func candidates(in context: ModelContext) -> [RecapTripCandidate] {
        var descriptor = FetchDescriptor<Ride>(
            predicate: #Predicate { $0.endTime != nil && !$0.purgePending && !$0.isSample && !$0.pendingDelete }
        )
        descriptor.propertiesToFetch = [
            \Ride.id, \Ride.startTime, \Ride.endTime, \Ride.persona, \Ride.distanceMeters, \Ride.avgSpeedMps,
        ]
        let rides = ((try? context.fetch(descriptor)) ?? []).filter { ride in
            ride.endTime.map { $0 > ride.startTime } ?? false
        }
        let groups = (try? RideJoins.active(in: context, rides: rides)) ?? []
        let joined = Dictionary(uniqueKeysWithValues: groups.map { ($0.legs[0].id, $0) })
        let hidden = Set(groups.flatMap { $0.legs.dropFirst().map(\.id) })
        return rides.filter { !hidden.contains($0.id) }.compactMap { ride in
            if let group = joined[ride.id] {
                let millis = group.legs.reduce(Int64(0)) { $0 + $1.aggregateSnapshot.movingDurationMillis }
                return RecapHistoryEntry.candidate(
                    id: ride.id, startedAt: ride.startTime, distanceMeters: group.meters, persona: ride.ridePersona,
                    averageSpeedMps: millis > 0 ? group.meters * 1000 / Double(millis) : 0,
                    isSample: false, pendingDelete: false)
            }
            return RecapHistoryEntry.candidate(
                id: ride.id, startedAt: ride.startTime, distanceMeters: max(0, ride.distanceMeters ?? 0),
                persona: ride.ridePersona, averageSpeedMps: max(0, ride.avgSpeedMps ?? 0),
                isSample: ride.isSample, pendingDelete: ride.pendingDelete)
        }
    }

    /// A delivered reminder spends the budget at the moment it was shown and marks its recap as
    /// announced. Returns the periods to report as `recap_ready` (once per recap, as Android sends it
    /// when the reminder posts). Settling on the next refresh, not at scheduling, is what lets a recompute cancel a
    /// pending reminder without having spent anything (the return notice does the same).
    static func settleDelivered(
        _ delivered: [(date: Date, period: String?, key: String?)],
        preferences: RecapPreferences,
        ledger: ProactiveLedger
    ) -> [RecapPeriod] {
        var ready: [RecapPeriod] = []
        for item in delivered.sorted(by: { $0.date < $1.date }) {
            guard let raw = item.period, let period = RecapPeriod(rawValue: raw), let key = item.key,
                  preferences.lastNotifiedKey(period) != key else { continue }
            preferences.recordNotified(period, key: key)
            ledger.recordProactiveSent(at: Int64(item.date.timeIntervalSince1970 * 1000))
            if preferences.recordReady(period, key: key) { ready.append(period) }
        }
        return ready
    }

    private static var pendingRecompute: Task<Void, Never>?

    /// Rides changed (a ride ended, an import, a delete, a join, a sync). Sync can change many at
    /// once, so the recompute waits two quiet seconds.
    static func ridesChanged() {
        pendingRecompute?.cancel()
        pendingRecompute = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    /// Settles what fired, then schedules the next reminder, or nothing.
    static func refresh(
        now: Date = Date(),
        calendar: Calendar = .current,
        ledger: ProactiveLedger? = nil,
        preferences: RecapPreferences = RecapPreferences()
    ) async {
        let ledger = ledger ?? ProactiveLedger()
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().filter { $0.request.identifier == identifier }
        for period in settleDelivered(
            delivered.map { (date: $0.date, period: $0.request.content.userInfo[periodKey] as? String,
                             key: $0.request.content.userInfo[windowKey] as? String) },
            preferences: preferences, ledger: ledger) {
            TelemetryManager.shared.trackRecap(RecapTelemetry.ready(period))
        }
        center.removePendingNotificationRequests(withIdentifiers: [identifier])

        guard FeatureFlagsManager.shared.isEnabled(.rxRecap), preferences.remindersEnabled,
              let context = DataRepository.shared.container?.mainContext else { return }
        // Follows the permission already given and never asks, like the weekly notice.
        let settings = await center.notificationSettings()
        let allowed: [UNAuthorizationStatus] = [.authorized, .provisional, .ephemeral]
        guard allowed.contains(settings.authorizationStatus) else { return }

        let candidates = candidates(in: context)
        guard !candidates.isEmpty else { return }
        let lastSent = ledger.lastProactiveSentAtMillis
        guard let next = RecapReminderSchedule.nextFire(
            after: now, calendar: calendar, remindersEnabled: true,
            lastNotifiedKey: { preferences.lastNotifiedKey($0) },
            isEligible: { RecapTripSelector.select(window: $0, candidates: candidates).isEligible },
            allowsFireAt: { fireAt in
                RecapReminderSchedule.allowsFire(at: fireAt, calendar: calendar, lastProactiveSentAtMillis: lastSent,
                                                 tripsInWeek: { week in candidates.filter { week.contains($0.startedAt) }.count })
            }
        ) else { return }

        let selection = RecapTripSelector.select(window: next.window, candidates: candidates)
        let message = message(for: selection, unit: UnitSettings.shared.unit)
        let content = UNMutableNotificationContent()
        content.title = message.title
        content.body = message.body
        content.userInfo = [periodKey: next.window.period.rawValue, windowKey: next.window.key]
        // Android posts it at low priority: it belongs in the list, not ahead of everything else.
        content.interruptionLevel = .passive
        let trigger: UNNotificationTrigger
        if next.fireAt <= now.addingTimeInterval(1) {
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        } else {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: next.fireAt)
            trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        }
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        } catch {
            CrashlyticsErrorLogger.shared.recordError(error)
        }
    }
}
