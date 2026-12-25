import Foundation

/// The app's tabs, left to right as `ClassicHomeLayout.tabs` orders them.
nonisolated enum AppTab: Hashable, Sendable {
    case home, history, community, settings
}

/// TASK-470 (SCOPE_1.9.8 §6, §14): Classic Home's tab bar, "Home · History · You".
///
/// - While `rx_home_world` is off (and nothing is forced for QA), today's four tabs, unchanged.
/// - On, the Settings tab is "You", with a person icon, as in the design canvas.
/// - Community goes whenever `rx_live_ride` is on, in either layout: §14 removes the Groups and
///   Community entry points "behind the same flag", as Android #88 does. With it off, "Classic
///   keeps today's Community tab", so no working feature disappears.
///
/// Gamified has no tab bar at all; that's `HomeView`'s, not this.
nonisolated enum ClassicHomeLayout {
    /// Classic's new layout shows with the flag on, or with a view forced in a debug build so QA
    /// can check it before the flag is on anywhere.
    static func isOn(homeWorldFlagOn: Bool, forced: HomeViewKind?) -> Bool {
        homeWorldFlagOn || forced != nil
    }

    static func tabs(liveRideOn: Bool) -> [AppTab] {
        liveRideOn ? [.home, .history, .settings] : [.home, .history, .community, .settings]
    }

    /// A key for `LocalizationHelper`; "You" is already translated in all seven languages.
    static func settingsTabTitleKey(layoutOn: Bool) -> String {
        layoutOn ? "You" : "Settings"
    }

    static func settingsTabIcon(layoutOn: Bool) -> String {
        layoutOn ? "person.fill" : "gearshape.fill"
    }

    /// Where a tab that's gone sends the person instead: Home.
    static func reachable(_ tab: AppTab, in tabs: [AppTab]) -> AppTab {
        tabs.contains(tab) ? tab : .home
    }
}
