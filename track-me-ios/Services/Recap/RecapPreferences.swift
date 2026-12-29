import Foundation

/// The recap's own stored state (SCOPE_1.9.8 §13), with the same keys and default as Android's
/// `RecapPreferencesStore`:
/// - **Reminders**, the Settings switch "Recap reminders": on unless the rider turned it off.
///   Bind a toggle with `@AppStorage(RecapPreferences.remindersEnabledKey)` and default `true`.
/// - **Last announced** recap per period, so a recap's reminder goes out once.
/// - **Last ready** recap per period, so `recap_ready` is sent once per recap.
///
/// Keys are recap-only; nothing here is read by onboarding or any other gate.
nonisolated struct RecapPreferences {
    static let remindersEnabledKey = "recap_reminders_enabled"
    static let homeCardClosedKey = "recap_home_card_closed"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var remindersEnabled: Bool {
        get { defaults.object(forKey: Self.remindersEnabledKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.remindersEnabledKey) }
    }

    func lastNotifiedKey(_ period: RecapPeriod) -> String? {
        defaults.string(forKey: "recap_last_notified_\(period.rawValue)")
    }

    func recordNotified(_ window: RecapWindow) {
        recordNotified(window.period, key: window.key)
    }

    /// A delivered reminder carries only its period and key, not its dates.
    func recordNotified(_ period: RecapPeriod, key: String) {
        defaults.set(key, forKey: "recap_last_notified_\(period.rawValue)")
    }

    /// The recap whose Home card the rider opened or closed (`ClassicRecapAvailability.homeCardKey`):
    /// Home no longer shows that one (Product 28 Dec, as Android #121). A later recap shows again.
    var homeCardClosed: String? { defaults.string(forKey: Self.homeCardClosedKey) }

    func closeHomeCard(_ key: String) {
        defaults.set(key, forKey: Self.homeCardClosedKey)
    }

    func lastReadyKey(_ period: RecapPeriod) -> String? {
        defaults.string(forKey: "recap_last_ready_\(period.rawValue)")
    }

    /// Records the recap as ready and says whether this is the first time, which is when
    /// `recap_ready` is sent.
    @discardableResult
    func recordReady(_ window: RecapWindow) -> Bool {
        recordReady(window.period, key: window.key)
    }

    @discardableResult
    func recordReady(_ period: RecapPeriod, key: String) -> Bool {
        guard lastReadyKey(period) != key else { return false }
        defaults.set(key, forKey: "recap_last_ready_\(period.rawValue)")
        return true
    }
}
