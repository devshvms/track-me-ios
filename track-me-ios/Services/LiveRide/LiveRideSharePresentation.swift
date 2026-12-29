import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): what the Live ride share sheet shows, iOS's twin of the decisions in
/// Android's `LiveRideShareSheetContent`. A live session shows its counts, link and Stop (or Leave,
/// for a joined rider). Otherwise it offers durations and a start button whose action and label
/// depend on whether a ride is recording and whether "Share live" is on. Every text uses one
/// `localeCode`, so the whole sheet is in one language.
struct LiveRideSharePresentation: Equatable {
    /// What the main button does when nothing is live yet.
    enum StartAction: Equatable {
        /// Start recording without a live session ("Share live" off, nothing recording).
        case rideWithoutLive
        /// Start recording and go live together ("Start & share").
        case startAndShare
        /// Go live on the ride already recording ("Go live").
        case goLive
    }

    enum Mode: Equatable {
        case active(headline: String, link: String?, stopLabel: String)
        case setup(showsShareLiveSwitch: Bool, showsDuration: Bool, action: StartAction, label: String, isEnabled: Bool)
    }

    /// TASK-468: a live session laid out as the LiveShare board (Product, 26 Dec 07:08 and 08:09).
    struct ActiveBoard: Equatable {
        /// "Share this ride" and "Anyone with the link can watch you… join and walk with you."
        let title: String
        let body: String
        /// The link as shown, host and path only ("trackme.shvms.in/live/8f3k2q"). Nil without a link.
        let linkText: String?
        let copyLabel: String
        let shareLinkLabel: String
        /// "Let friends join / Off means watching only": the host's, and only for a session link
        /// with a join token (not a legacy invite, nor a watch-only share).
        let showsLetJoin: Bool
        let letJoinLabel: String
        let letJoinSubtitle: String
        /// "Notify trusted watchers / 2 people get a notice when you stop": the host's, when the
        /// session started with trusted watchers to notify (Product, 26 Dec 09:07). Off cancels the
        /// notice; with none there's nothing to switch.
        let showsNotify: Bool
        let notifyLabel: String
        let notifySubtitle: String
        /// "Manage trusted watchers": opens the trusted-watcher list (add, remove, auto-notify).
        let manageWatchersLabel: String
        /// The footer: the activity's icon with the riders, the eye with the watchers, as icons
        /// with numbers; plural spoken labels. Unknown counts aren't shown.
        let ridersCount: Int?
        let ridersAccessibilityLabel: String?
        let ridersSystemImage: String
        let watchersCount: Int?
        let watchersAccessibilityLabel: String?
        /// "Stop sharing" for the host, "Leave live ride" for a rider who joined.
        let stopLabel: String
        let closeLabel: String
    }

    struct DurationChip: Equatable {
        let minutes: Int
        let label: String
    }

    /// Android's `LiveShareDurations.LIVE_RIDE_OPTIONS`; a coupled session lasts at most 4 hours.
    static let durationOptions = LiveShareDurations.liveRideOptions
    static let defaultDurationMinutes = LiveShareDurations.liveRideDefaultMinutes

    let title: String
    let noun: String
    let subtitle: String
    let authNotice: String?
    let mode: Mode
    /// The board's layout of a live session; nil until something is live.
    let board: ActiveBoard?
    let isStarting: Bool
    let durationTitle: String
    let durationNote: String
    let durationUntilRideStopsNote: String
    let durationLimitNote: String
    let durationChips: [DurationChip]
    let shareLiveLabel: String
    /// "Let friends join" before the start, as on Android: shown whenever the start goes live.
    let showsLetJoinAtSetup: Bool
    let letJoinLabel: String
    let letJoinSubtitle: String
    let shareLinkLabel: String
    let copyLinkLabel: String
    let watchersTitle: String
    let inviteWatcherLabel: String
    let isInviteEnabled: Bool
    let watchersEmpty: String
    let autoNotifyLabel: String

    init(
        state: LiveRideState,
        activity: LiveRideActivity,
        isAuthenticated: Bool,
        isRecordingActive: Bool,
        offersRideWithoutLive: Bool,
        shareLiveEnabled: Bool,
        linkToShare: String? = nil,
        autoNotifyWatchers: Int = 0,
        selectedDurationMinutes: Int = defaultDurationMinutes,
        localeCode: String? = nil
    ) {
        func text(_ id: String) -> String { LiveRideStrings.text(id, localeCode: localeCode) ?? "" }
        func app(_ key: String) -> String { LocalizationHelper.localized(key, localeCode: localeCode) }

        let isActive = state.isActive
        isStarting = state.status == .starting
        let effectiveActivity = isActive ? state.activity : activity
        title = text("liveRideTitle")
        noun = LiveRideStrings.liveNoun(effectiveActivity, localeCode: localeCode)
        subtitle = text("liveRideSubtitle")
        authNotice = isAuthenticated ? nil : app("Sign in to share your live location.")

        if isActive {
            showsLetJoinAtSetup = false
            let isHost = state.role != .joinedRider
            let shared = (linkToShare ?? state.shareLink)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sharedLink = (shared?.isEmpty ?? true) ? nil : shared
            board = ActiveBoard(
                title: LiveRideSheetStrings.text("liveShareTitle", localeCode: localeCode),
                body: LiveRideSheetStrings.shareBody(effectiveActivity, link: sharedLink, localeCode: localeCode),
                linkText: sharedLink.map(LiveRideLink.displayText(for:)),
                copyLabel: LiveRideSheetStrings.text("liveShareCopy", localeCode: localeCode),
                shareLinkLabel: LiveRideSheetStrings.text("liveShareLink", localeCode: localeCode),
                showsLetJoin: isHost && (state.shareLink.map(LiveRideLink.carriesJoinToken) ?? false),
                letJoinLabel: LiveRideSheetStrings.text("liveShareLetJoin", localeCode: localeCode),
                letJoinSubtitle: LiveRideSheetStrings.text("liveShareLetJoinSub", localeCode: localeCode),
                showsNotify: isHost && autoNotifyWatchers > 0,
                notifyLabel: LiveRideSheetStrings.text("liveShareNotify", localeCode: localeCode),
                notifySubtitle: LiveRideSheetStrings.notifySubtitle(trustedWatchers: autoNotifyWatchers, localeCode: localeCode),
                manageWatchersLabel: LiveRideSheetStrings.text("liveShareManageWatchers", localeCode: localeCode),
                ridersCount: state.ridersCount.map { max($0, 0) },
                ridersAccessibilityLabel: state.ridersCount.map {
                    LiveRideSheetStrings.ridersLabel(effectiveActivity, count: $0, localeCode: localeCode)
                },
                ridersSystemImage: LiveRideJoinPresentation.symbol(for: effectiveActivity),
                watchersCount: state.watchersCount.map { max($0, 0) },
                watchersAccessibilityLabel: state.watchersCount.map {
                    LiveRideSheetStrings.watchersLabel(count: $0, localeCode: localeCode)
                },
                stopLabel: isHost
                    ? LiveRideSheetStrings.text("liveShareStop", localeCode: localeCode)
                    : text("liveRideLeaveSession"),
                closeLabel: app("Close")
            )
            let counts = LiveRideStrings.formatCounts(
                effectiveActivity, riders: state.ridersCount, watchers: state.watchersCount, localeCode: localeCode
            )
            let link = state.shareLink?.trimmingCharacters(in: .whitespacesAndNewlines)
            mode = .active(
                headline: counts ?? noun,
                link: (link?.isEmpty ?? true) ? nil : link,
                stopLabel: text(state.role == .joinedRider ? "liveRideLeaveSession" : "liveRideStopSharing")
            )
        } else {
            board = nil
            showsLetJoinAtSetup = isRecordingActive || shareLiveEnabled || !offersRideWithoutLive
            let canSkipLive = !isRecordingActive && offersRideWithoutLive
            let skipsLive = canSkipLive && !shareLiveEnabled
            let action: StartAction = skipsLive ? .rideWithoutLive : (isRecordingActive ? .goLive : .startAndShare)
            let label: String
            switch action {
            case .rideWithoutLive: label = app("Start")
            case .startAndShare: label = text("liveRideStartAndShare")
            case .goLive: label = text("liveRideCardCta")
            }
            mode = .setup(
                showsShareLiveSwitch: canSkipLive,
                showsDuration: isRecordingActive || shareLiveEnabled,
                action: action,
                label: label,
                isEnabled: !isStarting && (isAuthenticated || skipsLive)
            )
        }

        durationTitle = app("Share duration")
        durationUntilRideStopsNote = text("liveRideUntilRideStopsNote")
        durationLimitNote = text("liveRideDurationLimitNote")
        durationNote = LiveShareDurations.isLiveRideUntilRideStops(selectedDurationMinutes)
            ? durationUntilRideStopsNote
            : durationLimitNote
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        durationChips = Self.durationOptions.map { minutes in
            if LiveShareDurations.isLiveRideUntilRideStops(minutes) {
                return DurationChip(minutes: minutes, label: text("liveShareUntilRideStops"))
            }
            let hours = minutes >= 60 && minutes % 60 == 0
            let format = app(hours ? "%@ hr" : "%@ min")
            return DurationChip(
                minutes: minutes,
                label: String(format: format, locale: Locale(identifier: code), String(hours ? minutes / 60 : minutes))
            )
        }
        shareLiveLabel = text("liveRideShareLiveSwitch")
        letJoinLabel = LiveRideSheetStrings.text("liveShareLetJoin", localeCode: localeCode)
        letJoinSubtitle = LiveRideSheetStrings.text("liveShareLetJoinSub", localeCode: localeCode)
        shareLinkLabel = app("Share link")
        copyLinkLabel = app("Copy link")
        watchersTitle = app("Trusted Watchers")
        inviteWatcherLabel = app("Invite Watcher")
        isInviteEnabled = isAuthenticated
        watchersEmpty = app("No trusted watchers yet. Invite friends or family via link.")
        autoNotifyLabel = app("Auto-notify")
    }

    func note(forDurationMinutes minutes: Int) -> String {
        LiveShareDurations.isLiveRideUntilRideStops(minutes)
            ? durationUntilRideStopsNote
            : durationLimitNote
    }
}
