import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): what the join sheet shows for a Live ride link, decided as Android's
/// `LiveRideJoinSheetContent` decides it. Pure, so tests cover every state without a network or a view.
///
/// - The title is "<host>'s live walk" (or ride, run, drive), from the session's activity.
/// - Under it: "2 walking · 3 watching" when counts are known, else "Watch only" for a link without
///   an invite.
/// - **Join** (worded by activity) shows only for a link with an invite and a session still live.
///   Signed out, it reads "Sign in to join".
/// - **Watch** shows while the session is live: secondary beside Join, primary on a watch-only link.
struct LiveRideJoinPresentation: Equatable {
    enum JoinButton: Equatable {
        case hidden
        /// Signed in: "Join and walk"…
        case join(label: String)
        /// Signed out: "Sign in to join".
        case signInToJoin(label: String)
    }

    enum WatchButton: Equatable {
        case hidden
        case primary(sessionId: String)
        case secondary(sessionId: String)
    }

    let activity: LiveRideActivity
    let title: String
    /// "2 walking · 3 watching", or nil when no count is known.
    let countsLine: String?
    /// "Watch only", shown when there's no count line and the link carries no invite.
    let watchOnlyBadge: String?
    /// "Loading live location…" while the session is fetched.
    let loadingLine: String?
    /// Shown when the session has ended or can't be found.
    let endedNotice: String?
    let errorMessage: String?
    /// "Joining starts your own recording…", shown whenever the link can join.
    let joinConsent: String?
    let join: JoinButton
    let watch: WatchButton
    /// "Watch" and "Cancel", in the same language as the rest of the sheet.
    let watchLabel: String
    let cancelLabel: String
    /// While a join is in flight, Join shows progress and Join and Watch are disabled (as on Android,
    /// a watch-only link's Watch stays enabled).
    let isJoining: Bool
    /// Sent with the join, for the `live_ride_joined` count bucket.
    let watchersCount: Int?

    init(
        invite: LiveRideDeepLink,
        snapshot: LiveSessionSnapshot?,
        isFetchingPreview: Bool,
        sessionEndedOrMissing: Bool,
        isAuthenticated: Bool,
        isJoining: Bool,
        errorMessage: String?,
        localeCode: String? = nil
    ) {
        let activity = snapshot?.liveRide?.activity ?? .cycle
        let counts = snapshot?.liveRide?.counts
        let noun = LiveRideStrings.liveNoun(activity, localeCode: localeCode)
        let host = snapshot?.username.trimmingCharacters(in: .whitespacesAndNewlines)

        self.activity = activity
        if let host, !host.isEmpty {
            title = LiveRideStrings.format("liveRideHostLiveHeader", localeCode: localeCode, host, noun) ?? noun
        } else {
            title = noun
        }
        countsLine = LiveRideStrings.formatCounts(
            activity, riders: counts?.riders, watchers: counts?.watchers, localeCode: localeCode
        )
        watchOnlyBadge = countsLine == nil && !invite.canJoin
            ? LiveRideStrings.text("liveRideWatchOnlyBadge", localeCode: localeCode) : nil
        loadingLine = isFetchingPreview
            ? LocalizationHelper.localized("Loading live location…", localeCode: localeCode) : nil
        endedNotice = sessionEndedOrMissing
            ? LocalizationHelper.localized("This live sharing session has ended or expired.", localeCode: localeCode) : nil
        let trimmedError = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.errorMessage = (trimmedError?.isEmpty ?? true) ? nil : trimmedError
        joinConsent = invite.canJoin ? LiveRideStrings.text("liveRideJoinConsent", localeCode: localeCode) : nil

        if invite.canJoin && !sessionEndedOrMissing {
            join = isAuthenticated
                ? .join(label: LiveRideStrings.joinAction(activity, localeCode: localeCode))
                : .signInToJoin(label: LiveRideStrings.text("liveRideSignInToJoin", localeCode: localeCode) ?? "")
        } else {
            join = .hidden
        }

        if let sessionId = invite.sessionId, !sessionId.isEmpty, !sessionEndedOrMissing {
            watch = invite.canJoin ? .secondary(sessionId: sessionId) : .primary(sessionId: sessionId)
        } else {
            watch = .hidden
        }
        watchLabel = LiveRideStrings.text("liveRideWatchAction", localeCode: localeCode) ?? ""
        cancelLabel = LocalizationHelper.localized("Cancel", localeCode: localeCode)
        self.isJoining = isJoining
        watchersCount = counts?.watchers
    }

    /// Watch is disabled during a join only when it sits beside Join (Android's `enabled = !isJoining`
    /// on the outlined button; the watch-only button has no such gate).
    var isWatchEnabled: Bool {
        if case .secondary = watch { return !isJoining }
        return true
    }
}
