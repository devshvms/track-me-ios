import Foundation

// TASK-456/461 (1.9.8 spike): which Home shows, Classic ("2026") or Gamified ("2027")
// (SCOPE_1.9.8 §6). Code, flags and telemetry keep the names classic and gamified.

nonisolated enum HomeViewKind: String, CaseIterable, Sendable {
    case classic, gamified
}

/// The person's choice, remembered on the device and working offline (§6).
nonisolated struct HomeViewStore: @unchecked Sendable {
    static let choiceKey = "home_view_choice"
    /// Debug builds only: forces a view for QA (`rx_home_world_force`, §6).
    static let forceKey = "rx_home_world_force"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var stored: HomeViewKind? {
        defaults.string(forKey: Self.choiceKey).flatMap(HomeViewKind.init(rawValue:))
    }

    func remember(_ view: HomeViewKind) {
        defaults.set(view.rawValue, forKey: Self.choiceKey)
    }

    /// Nil in release builds whatever is stored, so QA overrides can't reach users.
    var forced: HomeViewKind? {
        #if DEBUG
        return defaults.string(forKey: Self.forceKey).flatMap(HomeViewKind.init(rawValue:))
        #else
        return nil
        #endif
    }
}

nonisolated enum HomeViewChoice {
    /// The view a person gets before they have ever switched.
    /// Pending shvm (§6 "Claude's proposal, shvm to confirm": a random 50/50 for new 1.9.8
    /// installs, Classic for existing users). Classic for everyone until that is confirmed,
    /// which is also what the flag-off state shows.
    static let unconfirmedDefault: HomeViewKind = .classic

    /// The toggle shows only while `rx_home_world` is on.
    static func showsToggle(flagOn: Bool, forced: HomeViewKind?) -> Bool {
        flagOn && forced == nil
    }

    /// A debug force wins (QA checks the World before the flag is on); otherwise the flag off
    /// shows Classic, and the flag on shows the remembered choice, else the default.
    static func effective(flagOn: Bool, forced: HomeViewKind?, stored: HomeViewKind?,
                          defaultView: HomeViewKind = unconfirmedDefault) -> HomeViewKind {
        if let forced { return forced }
        guard flagOn else { return .classic }
        return stored ?? defaultView
    }

    static func effective(flags: FeatureFlagsManager = .shared, store: HomeViewStore = HomeViewStore()) -> HomeViewKind {
        effective(flagOn: flags.isEnabled(.rxHomeWorld), forced: store.forced, stored: store.stored)
    }
}
