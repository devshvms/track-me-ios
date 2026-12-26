import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): what the join sheet shows for a Live ride link, laid out as the
/// LiveJoin board (`#artboard-LiveJoin`, Product's 07:08 calls). Pure, so tests cover every state
/// without a network or a view.
///
/// - The sheet reads the live session first, the same read a watcher makes: the host on a map with
///   a "Live" pill, "Neha's live ride" (the no-name title when the session has no name), and
///   "Cycling · 18m · 6.2 km".
/// - Two tiles: the activity's icon with the riders, the eye with the watchers. Their spoken labels
///   are plurals ("2 riding", "3 watching"). A count that isn't known isn't shown.
/// - A link without an invite says "Shared to watch only".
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
    /// The first word of the session's name, for the map marker. Nil when the session has none.
    let hostFirstName: String?
    /// "Cycling · 18m · 6.2 km", once the session is read and while it's live.
    let subtitle: String?
    /// The map's "Live" pill, while the session is live.
    let liveBadge: String?
    /// The host's route and where they are now, for the map. Empty and nil until the session is read.
    let route: [LiveViewerPoint]
    let hostPoint: LiveViewerPoint?
    /// The riders tile: the activity's icon, the count, and its spoken label. Nil when unknown.
    let ridersCount: Int?
    let ridersAccessibilityLabel: String?
    let ridersSystemImage: String
    /// The watchers tile's spoken label ("3 watching"). The count is `watchersCount`.
    let watchersAccessibilityLabel: String?
    /// "Shared to watch only", for a link that carries no invite.
    let watchOnlyBadge: String?
    /// "Loading live location…" while the session is fetched.
    let loadingLine: String?
    /// Shown when the session has ended or can't be found.
    let endedNotice: String?
    let errorMessage: String?
    /// "Joining starts your own recording. Everyone who joins sees each other…", whenever the link can join.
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
        distanceUnit: UnitSystem = .metric,
        now: Date = Date(),
        localeCode: String? = nil
    ) {
        let activity = snapshot?.liveRide?.activity ?? .cycle
        let counts = snapshot?.liveRide?.counts
        let isLive = snapshot != nil && !sessionEndedOrMissing

        self.activity = activity
        hostFirstName = Self.firstName(snapshot?.username)
        title = LiveRideSheetStrings.joinTitle(activity, hostFirstName: hostFirstName, localeCode: localeCode)
        if isLive, let snapshot {
            subtitle = [
                LocalizationHelper.localized(activity.persona.displayName, localeCode: localeCode),
                LiveSessionViewerRepository.parseTimestamp(snapshot.startedAt).map { start in
                    let end = LiveSessionViewerRepository.parseTimestamp(snapshot.endedAt) ?? now
                    return LiveRideSheetStrings.elapsed(minutes: Int(max(0, end.timeIntervalSince(start)) / 60),
                                                        localeCode: localeCode)
                },
                UnitFormatter.distance(meters: snapshot.totalDistanceMeters, unit: distanceUnit, decimals: 1),
            ].compactMap { $0 }.joined(separator: " · ")
        } else {
            subtitle = nil
        }
        liveBadge = isLive ? LiveRideSheetStrings.text("liveJoinLive", localeCode: localeCode) : nil
        route = snapshot?.path ?? []
        hostPoint = snapshot?.lastLocation.map { LiveViewerPoint(lat: $0.lat, lng: $0.lng) } ?? snapshot?.path.last
        ridersCount = counts?.riders.map { max($0, 0) }
        ridersAccessibilityLabel = counts?.riders.map {
            LiveRideSheetStrings.ridersLabel(activity, count: $0, localeCode: localeCode)
        }
        ridersSystemImage = Self.symbol(for: activity)
        watchersAccessibilityLabel = counts?.watchers.map {
            LiveRideSheetStrings.watchersLabel(count: $0, localeCode: localeCode)
        }
        watchOnlyBadge = !invite.canJoin && !sessionEndedOrMissing
            ? LiveRideSheetStrings.text("liveJoinWatchOnly", localeCode: localeCode) : nil
        loadingLine = isFetchingPreview
            ? LocalizationHelper.localized("Loading live location…", localeCode: localeCode) : nil
        endedNotice = sessionEndedOrMissing
            ? LiveRideSheetStrings.text("liveJoinEnded", localeCode: localeCode) : nil
        let trimmedError = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.errorMessage = (trimmedError?.isEmpty ?? true) ? nil : trimmedError
        joinConsent = invite.canJoin && !sessionEndedOrMissing
            ? LiveRideSheetStrings.text("liveJoinNote", localeCode: localeCode) : nil

        if invite.canJoin && !sessionEndedOrMissing {
            join = isAuthenticated
                ? .join(label: LiveRideSheetStrings.joinAction(activity, localeCode: localeCode))
                : .signInToJoin(label: LiveRideStrings.text("liveRideSignInToJoin", localeCode: localeCode) ?? "")
        } else {
            join = .hidden
        }

        if let sessionId = invite.sessionId, !sessionId.isEmpty, !sessionEndedOrMissing {
            watch = invite.canJoin ? .secondary(sessionId: sessionId) : .primary(sessionId: sessionId)
        } else {
            watch = .hidden
        }
        watchLabel = LiveRideSheetStrings.text("liveJoinWatch", localeCode: localeCode)
        cancelLabel = LocalizationHelper.localized("Cancel", localeCode: localeCode)
        self.isJoining = isJoining
        watchersCount = counts?.watchers.map { max($0, 0) }
    }

    /// Android's `activityIcon`: walk, run, a bicycle for cycle and bike, a car.
    static func symbol(for activity: LiveRideActivity) -> String {
        switch activity {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle, .bike: return "bicycle"
        case .car: return "car.fill"
        }
    }

    /// The first word of the session's name: "Neha" for "Neha Rao". Nil when there's no name.
    static func firstName(_ username: String?) -> String? {
        let first = username?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace }).first
        return first.map(String.init)
    }

    /// Watch is disabled during a join only when it sits beside Join (Android's `enabled = !isJoining`
    /// on the outlined button; the watch-only button has no such gate).
    var isWatchEnabled: Bool {
        if case .secondary = watch { return !isJoining }
        return true
    }
}
