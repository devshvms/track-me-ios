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

    struct DurationChip: Equatable {
        let minutes: Int
        let label: String
    }

    /// Android's `LIVE_RIDE_DURATION_OPTIONS`; a coupled session lasts at most 4 hours.
    static let durationOptions = [30, 60, 120, LiveRideStrings.maxCoupledDurationMinutes]
    static let defaultDurationMinutes = 60

    let title: String
    let noun: String
    let subtitle: String
    let authNotice: String?
    let mode: Mode
    let isStarting: Bool
    let durationTitle: String
    let durationNote: String
    let durationChips: [DurationChip]
    let shareLiveLabel: String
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
        durationNote = text("liveRideDurationLimitNote")
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        durationChips = Self.durationOptions.map { minutes in
            let hours = minutes >= 60 && minutes % 60 == 0
            let format = app(hours ? "%@ hr" : "%@ min")
            return DurationChip(
                minutes: minutes,
                label: String(format: format, locale: Locale(identifier: code), String(hours ? minutes / 60 : minutes))
            )
        }
        shareLiveLabel = text("liveRideShareLiveSwitch")
        shareLinkLabel = app("Share link")
        copyLinkLabel = app("Copy link")
        watchersTitle = app("Trusted Watchers")
        inviteWatcherLabel = app("Invite Watcher")
        isInviteEnabled = isAuthenticated
        watchersEmpty = app("No trusted watchers yet. Invite friends or family via link.")
        autoNotifyLabel = app("Auto-notify")
    }
}
