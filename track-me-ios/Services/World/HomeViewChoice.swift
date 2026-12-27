import Foundation

// TASK-456/461 (1.9.8 spike): which Home shows, Classic ("2026") or Gamified ("2027")
// (SCOPE_1.9.8 §6). Code, flags and telemetry keep the names classic and gamified.

nonisolated enum HomeViewKind: String, CaseIterable, Sendable {
    case classic, gamified
}

/// New 1.9.8 installs and existing users (§6 Default view, §8: "The fair comparison is new
/// installs by their assigned default view").
nonisolated enum HomeViewCohort: String, Sendable {
    case new, existing
}

/// The person's choice, remembered on the device and working offline (§6).
nonisolated struct HomeViewStore: @unchecked Sendable {
    static let choiceKey = "home_view_choice"
    static let cohortKey = "home_view_cohort"
    static let assignedDefaultKey = "home_view_assigned_default"
    static let assignmentReportedKey = "home_view_assignment_reported"
    static let tryHintShownKey = "home_view_try_hint_shown"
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

    var cohort: HomeViewCohort? {
        defaults.string(forKey: Self.cohortKey).flatMap(HomeViewCohort.init(rawValue:))
    }

    /// The "Try the 2027 home" hint has been seen out, or the person switched (§6: one-time).
    var tryHintShown: Bool { defaults.bool(forKey: Self.tryHintShownKey) }

    func markTryHintShown() {
        defaults.set(true, forKey: Self.tryHintShownKey)
    }

    /// The default this install drew (§6: "kept for the life of the install").
    var assignedDefault: HomeViewKind? {
        defaults.string(forKey: Self.assignedDefaultKey).flatMap(HomeViewKind.init(rawValue:))
    }

    /// Records the cohort and the default it draws at the first launch of 1.9.8, and never again.
    /// Whether a phone is a new install can only be told then, so it's recorded whatever the
    /// default policy turns out to be. Call it right after `OnboardingGate.resolveAtLaunch()`,
    /// with the version `resolveAtLaunch` found before it wrote the current one.
    @discardableResult
    func recordCohortIfNeeded(onboarding: OnboardingState, previousVersion: String?, currentVersion: String,
                              drawsGamified: () -> Bool = { Bool.random() }) -> HomeViewCohort {
        if let cohort { return cohort }
        let cohort = HomeViewChoice.cohort(onboarding: onboarding, previousVersion: previousVersion, currentVersion: currentVersion)
        defaults.set(cohort.rawValue, forKey: Self.cohortKey)
        defaults.set(HomeViewChoice.drawDefault(cohort: cohort, drawsGamified: drawsGamified).rawValue, forKey: Self.assignedDefaultKey)
        return cohort
    }

    /// `experiment_assigned` while it's due: once per install, from the first time its drawn
    /// default is really the default (the policy confirmed and the flag on). Reading it marks
    /// nothing.
    func pendingAssignment(flagOn: Bool, policyConfirmed: Bool) -> HomeViewTelemetryEvent? {
        guard flagOn, policyConfirmed, !defaults.bool(forKey: Self.assignmentReportedKey),
              let cohort, let assignedDefault else { return nil }
        return HomeViewTelemetry.experimentAssigned(defaultView: assignedDefault, cohort: cohort)
    }

    /// Sends the assignment if it's due, and marks it sent only when `send` says it went out
    /// (Codex, #61 review: the analytics switch can hold it back). So it goes out exactly once
    /// per install: after a late flag, or once the person allows analytics, never twice.
    @discardableResult
    func deliverAssignment(flagOn: Bool, policyConfirmed: Bool, send: (HomeViewTelemetryEvent) -> Bool) -> Bool {
        guard let event = pendingAssignment(flagOn: flagOn, policyConfirmed: policyConfirmed), send(event) else { return false }
        defaults.set(true, forKey: Self.assignmentReportedKey)
        return true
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
    /// The view when an install has no recorded draw, and what the flag-off state shows: Classic.
    static let unconfirmedDefault: HomeViewKind = .classic

    /// §6's default, confirmed by shvm on 25 Dec 06:30 (SCOPE_1.9.8 §12.7): new 1.9.8 installs
    /// get 2026 or 2027 at random, 50/50, kept for the install; existing users start on 2026.
    /// Setting this back to false puts everyone on Classic again, draws kept.
    static let assignmentPolicyConfirmed = true

    /// New 1.9.8 install, or an existing user: someone who launched an earlier version, or whom
    /// onboarding already counts as existing (`legacy`) or done.
    static func cohort(onboarding: OnboardingState, previousVersion: String?, currentVersion: String) -> HomeViewCohort {
        if onboarding == .legacy || onboarding == .done { return .existing }
        if let previousVersion, !previousVersion.isEmpty, previousVersion != currentVersion { return .existing }
        return .new
    }

    /// §6: new installs draw 50/50, existing users get Classic.
    static func drawDefault(cohort: HomeViewCohort, drawsGamified: () -> Bool) -> HomeViewKind {
        cohort == .new && drawsGamified() ? .gamified : .classic
    }

    /// The default in force: the install's draw once the policy is confirmed, Classic until then.
    static func defaultView(assigned: HomeViewKind?, policyConfirmed: Bool = assignmentPolicyConfirmed) -> HomeViewKind {
        policyConfirmed ? (assigned ?? .classic) : unconfirmedDefault
    }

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

    /// The only write of the choice: a person's own switch (Codex, #61 review). What the flag or
    /// a QA force shows is never written back, so turning the flag off and on again, or a kill
    /// switch while away, gives back the view the person picked.
    static func personSwitched(to view: HomeViewKind, store: HomeViewStore = HomeViewStore()) {
        store.remember(view)
        store.markTryHintShown()
    }

    /// §6: existing users get a one-time hint on the toggle, "Try the 2027 home", while they're
    /// on Classic with the toggle showing, as Android's. Seen out (6 s) or any switch ends it.
    static func showsTryHint(cohort: HomeViewCohort?, hintShown: Bool, view: HomeViewKind, toggleShown: Bool) -> Bool {
        toggleShown && view == .classic && cohort == .existing && !hintShown
    }

    /// How long the hint stays, as Android's.
    static let tryHintSeconds: Double = 6

    /// Codex, #61 review: the World stands in for the Classic deck only while nothing on the
    /// deck needs action. Hands-free standby (its Stop) and a watcher's invitation (Watch) live
    /// only there, so while either is up the deck shows, with the toggle still on 2027.
    /// A watcher's invitation keeps the deck only while `rx_live_ride` is off. With it on, the World
    /// shows the Live ride card under its top row instead (Product 27 Dec 21:50, Android #111/#113).
    static func showsWorld(gamified: Bool, idleDashboard: Bool, trackingIdle: Bool, worldAvailable: Bool,
                           standbyActive: Bool, watcherInvite: Bool, liveRideOn: Bool = false) -> Bool {
        gamified && idleDashboard && trackingIdle && worldAvailable && !standbyActive
            && !(watcherInvite && !liveRideOn)
    }

    static func effective(flags: FeatureFlagsManager = .shared, store: HomeViewStore = HomeViewStore()) -> HomeViewKind {
        effective(flagOn: flags.isEnabled(.rxHomeWorld), forced: store.forced, stored: store.stored,
                  defaultView: defaultView(assigned: store.assignedDefault))
    }
}

/// The home view's events (§6 assignment, §7), enums and buckets only. Code and telemetry keep
/// the names classic and gamified (§6).
nonisolated struct HomeViewTelemetryEvent: Equatable, Sendable {
    let name: String
    let properties: [String: String]
}

nonisolated enum HomeViewTelemetry {
    nonisolated enum Source: String, Sendable { case launch, toggle }

    static func experimentAssigned(defaultView: HomeViewKind, cohort: HomeViewCohort) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "experiment_assigned",
                               properties: ["name": "home_view", "default": defaultView.rawValue, "cohort": cohort.rawValue])
    }

    static func shown(_ view: HomeViewKind, source: Source) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "home_view_shown", properties: ["view": view.rawValue, "source": source.rawValue])
    }

    static func switched(from: HomeViewKind, to: HomeViewKind) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "home_view_switched", properties: ["from": from.rawValue, "to": to.rawValue])
    }

    static func session(_ view: HomeViewKind, seconds: TimeInterval) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "home_view_session", properties: ["view": view.rawValue, "seconds": sessionBucket(seconds)])
    }

    /// What Home reports when the app opens: the view shown, and the assignment the first time
    /// it counts. Nothing while `rx_home_world` is off: there's no toggle, so no comparison.
    static func atLaunch(_ view: HomeViewKind, flagOn: Bool, assignment: HomeViewTelemetryEvent?) -> [HomeViewTelemetryEvent] {
        guard flagOn else { return [] }
        return [assignment, shown(view, source: .launch)].compactMap { $0 }
    }

    /// What a person's own switch reports. Not a re-read of the flag on return to the app, and
    /// nothing while the flag is off or when the view didn't change.
    static func toggled(from: HomeViewKind, to: HomeViewKind, flagOn: Bool) -> [HomeViewTelemetryEvent] {
        guard flagOn, from != to else { return [] }
        return [switched(from: from, to: to), shown(to, source: .toggle)]
    }

    /// §7: lt10, 10_30, 30_120, gt120. Exactly 120 s is gt120, as on Android.
    static func sessionBucket(_ seconds: TimeInterval) -> String {
        switch seconds {
        case ..<10: return "lt10"
        case ..<30: return "10_30"
        case ..<120: return "30_120"
        default: return "gt120"
        }
    }
}

/// Times visits to Home for `home_view_session` (§7; §8 reads "time on Home per visit").
///
/// A visit is the idle Home in the foreground: the Home tab selected, the app active and no ride
/// recording (a ride shows the same screen in both views, so it says nothing about the view).
/// It ends when any of those stops, and switching views ends one visit and starts the next.
/// Nothing while `rx_home_world` is off, like the other home view events.
nonisolated struct HomeViewVisitClock: Sendable {
    nonisolated struct Visit: Equatable, Sendable {
        let view: HomeViewKind
        let since: TimeInterval
    }

    private(set) var current: Visit?

    /// The view a person is visiting now, or nil when no visit counts.
    static func visibleView(_ view: HomeViewKind, onHomeTab: Bool, appActive: Bool, recording: Bool,
                            flagOn: Bool) -> HomeViewKind? {
        flagOn && onHomeTab && appActive && !recording ? view : nil
    }

    /// Call whenever anything `visibleView` reads changes, with a monotonic clock. Returns the
    /// session for the visit that just ended, if one did.
    mutating func update(visibleView: HomeViewKind?, now: TimeInterval) -> HomeViewTelemetryEvent? {
        if current?.view == visibleView { return nil }
        let ended = current.map { HomeViewTelemetry.session($0.view, seconds: max(0, now - $0.since)) }
        current = visibleView.map { Visit(view: $0, since: now) }
        return ended
    }
}
