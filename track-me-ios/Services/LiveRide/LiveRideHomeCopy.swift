import Foundation

/// TASK-468 (SCOPE_1.9.8 §14, §15): the short Live ride texts outside the sheets, each as Android
/// writes it: the ride screen's Live chip (`ActiveRideHudPanel`), Classic Home's Live ride card
/// (`LiveRideHomeCard`) and the invitation card a trusted watcher sees (`LiveRideInviteCard`).
enum LiveRideHomeCopy {
    /// The Live chip: the counts, else "live ride". Nothing unless a Live ride is live with
    /// `rx_live_ride` on, so the HUD keeps today's Live sharing pill otherwise.
    static func chipText(_ state: LiveRideState, liveRideEnabled: Bool, localeCode: String? = nil) -> String? {
        guard liveRideEnabled, state.isActive else { return nil }
        return LiveRideStrings.formatCounts(
            state.activity, riders: state.ridersCount, watchers: state.watchersCount, localeCode: localeCode
        ) ?? LiveRideStrings.liveNoun(state.activity, localeCode: localeCode)
    }

    /// The Classic card's counts: only while live and known; the card keeps its subtitle otherwise.
    static func homeCardCounts(_ state: LiveRideState, localeCode: String? = nil) -> String? {
        guard state.isActive else { return nil }
        return LiveRideStrings.formatCounts(state.activity, riders: state.ridersCount,
                                            watchers: state.watchersCount, localeCode: localeCode)
    }

    /// The Classic card's line: the counts while live; otherwise, or with no counts yet, the subtitle.
    static func homeCardLine(_ state: LiveRideState, localeCode: String? = nil) -> String {
        homeCardCounts(state, localeCode: localeCode)
            ?? LiveRideStrings.text("liveRideSubtitle", localeCode: localeCode) ?? ""
    }

    /// "Manage live ride" while live, else "Go live".
    static func homeCardAction(_ state: LiveRideState, localeCode: String? = nil) -> String {
        LiveRideStrings.text(state.isActive ? "liveRideManageCta" : "liveRideCardCta", localeCode: localeCode) ?? ""
    }

    /// "Asha started a live ride". Android defaults the activity to cycle when the invite has none.
    static func inviteTitle(riderName: String, activity: LiveRideActivity = .cycle, localeCode: String? = nil) -> String {
        LiveRideStrings.format(
            "liveRideInviteCardTitle", localeCode: localeCode,
            riderName, LiveRideStrings.liveNoun(activity, localeCode: localeCode)
        ) ?? riderName
    }
}
