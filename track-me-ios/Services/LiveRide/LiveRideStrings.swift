import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): Live ride's text. iOS mirrors Android #90's `liveRide*` keys and
/// texts word for word, all seven languages, as the recap does (`RecapStrings`).
///
/// Ids are Android's; values come from Localizable.xcstrings in the app language, keyed by the
/// English text as the rest of the app is. Android's `%1$s` is `%1$@`.
enum LiveRideStrings {
    static let keys: [String: String] = [
        "liveRideTitle": "Live ride",
        "liveRideCardCta": "Go live",
        "liveRideManageCta": "Manage live ride",
        "liveRideSubtitle": "Share one link so people can watch or ride along.",
        "liveRideShareLiveSwitch": "Share live",
        "liveRideNounWalk": "live walk",
        "liveRideNounRun": "live run",
        "liveRideNounRide": "live ride",
        "liveRideNounDrive": "live drive",
        "liveRideJoinWalk": "Join and walk",
        "liveRideJoinRun": "Join and run",
        "liveRideJoinRide": "Join and ride",
        "liveRideJoinDrive": "Join and drive",
        "liveRideWalkingSegment": "%1$d walking",
        "liveRideRunningSegment": "%1$d running",
        "liveRideRidingSegment": "%1$d riding",
        "liveRideDrivingSegment": "%1$d driving",
        "liveRideWatchingSegment": "%1$d watching",
        "liveRideWatchAction": "Watch",
        "liveRideJoinConsent": "Joining starts your own recording and shares your live position with riders in this session.",
        "liveRideHostLiveHeader": "%1$@'s %2$@",
        "liveRideDurationLimitNote": "Live ride links stay active for up to 4 hours.",
        "liveShareUntilRideStops": "Until ride stops",
        "liveRideUntilRideStopsNote": "Sharing stops when your ride ends, or after 4 hours.",
        "liveShareUntilRideStopsNote": "Sharing stops when your ride ends, or after 24 hours.",
        "liveRideStartAndShare": "Start & share",
        "liveRideStopSharing": "Stop live ride",
        "liveRideLeaveSession": "Leave live ride",
        "liveRideShareMessage": "Join or watch my %1$@ on TrackMe: %2$@",
        "liveRideSignInToJoin": "Sign in to join",
        "liveRideInviteCardTitle": "%1$@ started a %2$@",
        "liveRideWatchOnlyBadge": "Watch only",
        "liveRideWatchOnlyNotice": "Watch-only link created — riders can't join this session.",
        "liveRideStartFailed": "Couldn't start live ride. Try again.",
        "liveRideJoinFailed": "Couldn't join this live ride. Try again.",
    ]

    /// Android's `LiveRideCopy.MAX_COUPLED_DURATION_MINUTES`: the "up to 4 hours" note.
    static let maxCoupledDurationMinutes = 240

    /// One string in the app language (or `localeCode`), placeholders unfilled.
    static func text(_ id: String, localeCode: String? = nil) -> String? {
        keys[id].map { LocalizationHelper.localized($0, localeCode: localeCode) }
    }

    /// A string with its placeholders filled. Numbers use Latin digits, as on Android.
    static func format(_ id: String, localeCode: String? = nil, _ arguments: CVarArg...) -> String? {
        text(id, localeCode: localeCode).map { String(format: $0, arguments: arguments) }
    }

    /// "live walk", "live run", "live ride" or "live drive" (Android's `LiveRideCopy.liveNoun`).
    static func liveNoun(_ activity: LiveRideActivity, localeCode: String? = nil) -> String {
        let id: String
        switch activity.wordingFamily {
        case .walk: id = "liveRideNounWalk"
        case .run: id = "liveRideNounRun"
        case .ride: id = "liveRideNounRide"
        case .drive: id = "liveRideNounDrive"
        }
        return text(id, localeCode: localeCode) ?? ""
    }

    /// "Join and walk", "Join and ride"… (Android's `LiveRideCopy.joinAction`).
    static func joinAction(_ activity: LiveRideActivity, localeCode: String? = nil) -> String {
        let id: String
        switch activity.wordingFamily {
        case .walk: id = "liveRideJoinWalk"
        case .run: id = "liveRideJoinRun"
        case .ride: id = "liveRideJoinRide"
        case .drive: id = "liveRideJoinDrive"
        }
        return text(id, localeCode: localeCode) ?? ""
    }

    /// "%1$d walking", "%1$d riding"… (Android's `LiveRideCopy.activeSegmentTemplate`).
    static func activeSegmentId(_ activity: LiveRideActivity) -> String {
        switch activity.wordingFamily {
        case .walk: return "liveRideWalkingSegment"
        case .run: return "liveRideRunningSegment"
        case .ride: return "liveRideRidingSegment"
        case .drive: return "liveRideDrivingSegment"
        }
    }

    /// "2 walking · 3 watching" when both counts are known, the known half alone when one is, and
    /// nil when neither is, so the UI hides the line rather than show a made-up zero (Android's
    /// `LiveRideCopy.formatCounts`). Negative counts read as 0.
    static func formatCounts(
        _ activity: LiveRideActivity,
        riders: Int?,
        watchers: Int?,
        localeCode: String? = nil
    ) -> String? {
        let ridersPart = riders.flatMap { format(activeSegmentId(activity), localeCode: localeCode, max($0, 0)) }
        let watchersPart = watchers.flatMap { format("liveRideWatchingSegment", localeCode: localeCode, max($0, 0)) }
        switch (ridersPart, watchersPart) {
        case let (riders?, watchers?): return "\(riders) · \(watchers)"
        case let (riders?, nil): return riders
        case let (nil, watchers?): return watchers
        case (nil, nil): return nil
        }
    }
}
