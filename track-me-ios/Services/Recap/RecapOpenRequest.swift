import Foundation
import Observation

/// TASK-465 (iOS), SCOPE_1.9.8 §13: tapping the recap reminder opens History's recap sheet on the
/// period it announced, as Android's `ACTION_OPEN_RECAP_VIDEO` does. The tap only records the
/// request; ContentView switches to History, and History opens the sheet and consumes it, the
/// pattern `GroupRideManager.pendingJoinCode` already uses.
@MainActor
@Observable
final class RecapOpenRequest {
    static let shared = RecapOpenRequest()

    private(set) var pendingPeriod: RecapPeriod?

    /// Opens History's recap sheet on `period` with the given telemetry `source`.
    /// Does nothing when `rx_recap` is off (no event, and no request for History to refuse).
    func open(_ period: RecapPeriod, source: RecapTelemetry.Source, flagOn: Bool? = nil) {
        guard flagOn ?? FeatureFlagsManager.shared.isEnabled(.rxRecap) else { return }
        TelemetryManager.shared.trackRecap(RecapTelemetry.opened(period, source: source))
        pendingPeriod = period
    }

    /// From the notification's `userInfo`. Reports `recap_opened {period, source: notification}`.
    /// A reminder delivered before `rx_recap` turned off does nothing when tapped: no event, and no
    /// request for History to refuse (Gemini's #63 review).
    func openFromNotification(_ userInfo: [AnyHashable: Any], flagOn: Bool? = nil) {
        guard let raw = userInfo[RecapReminderScheduler.periodKey] as? String,
              let period = RecapPeriod(rawValue: raw) else { return }
        open(period, source: .notification, flagOn: flagOn)
    }

    func consume() -> RecapPeriod? {
        defer { pendingPeriod = nil }
        return pendingPeriod
    }

    /// The period the sheet opens on. A reminder tapped after its recap stopped being offered (a
    /// year recap in February) opens on the sheet's usual period instead of an empty one.
    nonisolated static func openingPeriod(requested: RecapPeriod, now: Date, calendar: Calendar = .current) -> RecapPeriod {
        RecapHistoryEntry.availablePeriods(now: now, calendar: calendar).contains(requested)
            ? requested : RecapHistoryEntry.openingPeriod
    }
}
