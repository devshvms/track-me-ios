import CoreLocation
import Foundation

nonisolated enum OnboardingState: String, Equatable {
    case pending
    case done
    case legacy
}

struct OnboardingOutcome {
    let attempts: Int
    let furthestPage: Int
    let usedSkip: Bool
    let seconds: Int
    /// `-1` means never visited; `0` means visited for less than one second.
    let welcomeDwellSeconds: Int
    let rideDwellSeconds: Int
    let historyDwellSeconds: Int
    let togetherDwellSeconds: Int
    let permissionsDwellSeconds: Int
    let readyDwellSeconds: Int
    let analyticsOptIn: Bool
    let locationGranted: Bool
    let notificationsGranted: Bool
    /// Local handoff only; deliberately omitted from telemetry properties.
    let selectedPersona: RidePersona

    var telemetryProperties: [String: Any] {
        [
            "attempts": attempts,
            "furthest_page": furthestPage,
            "used_skip": usedSkip,
            "seconds": seconds,
            "dwell_welcome_seconds": welcomeDwellSeconds,
            "dwell_ride_seconds": rideDwellSeconds,
            "dwell_history_seconds": historyDwellSeconds,
            "dwell_together_seconds": togetherDwellSeconds,
            "dwell_permissions_seconds": permissionsDwellSeconds,
            "dwell_ready_seconds": readyDwellSeconds,
            "analytics_opt_in": analyticsOptIn,
            "location_granted": locationGranted,
            "notifications_granted": notificationsGranted
        ]
    }
}

/// In-memory, monotonic page timing. No intermediate value is persisted or transmitted.
nonisolated final class OnboardingDwellAccumulator {
    private var totals: [TimeInterval]
    private var visited: [Bool]
    private var activePage: Int?
    private var segmentStartedAt: TimeInterval?
    private var isRunning = true

    init(pageCount: Int) {
        precondition(pageCount > 0)
        totals = Array(repeating: 0, count: pageCount)
        visited = Array(repeating: false, count: pageCount)
    }

    func enter(page: Int, at now: TimeInterval) {
        precondition(totals.indices.contains(page))
        if activePage == page, segmentStartedAt != nil { return }
        closeSegment(at: now)
        activePage = page
        visited[page] = true
        segmentStartedAt = isRunning ? now : nil
    }

    func pause(at now: TimeInterval) {
        closeSegment(at: now)
        segmentStartedAt = nil
        isRunning = false
    }

    func resume(page: Int, at now: TimeInterval) {
        precondition(totals.indices.contains(page))
        isRunning = true
        if activePage != page {
            closeSegment(at: now)
            activePage = page
            segmentStartedAt = nil
        }
        visited[page] = true
        if segmentStartedAt == nil { segmentStartedAt = now }
    }

    func snapshotSeconds(at now: TimeInterval) -> [Int] {
        var snapshot = totals
        if let activePage, let segmentStartedAt {
            snapshot[activePage] += max(0, now - segmentStartedAt)
        }
        return snapshot.indices.map { visited[$0] ? Int(snapshot[$0].rounded(.down)) : -1 }
    }

    private func closeSegment(at now: TimeInterval) {
        guard let activePage, let segmentStartedAt else { return }
        totals[activePage] += max(0, now - segmentStartedAt)
    }
}

@MainActor
protocol OnboardingTelemetryClient {
    func updateLocalConsent(_ enabled: Bool)
    func trackOnboardingCompleted(_ outcome: OnboardingOutcome)
    func trackOnboardingStepViewed(step: String, stepIndex: Int, defaults: UserDefaults)
    func trackLocationPermissionResult(
        result: Week1FunnelTelemetry.LocationPermissionResult,
        background: Week1FunnelTelemetry.BackgroundLocationState,
        surface: Week1FunnelTelemetry.PermissionSurface
    )
}

extension TelemetryManager: OnboardingTelemetryClient {}

enum OnboardingGate {
    static let stateKey = "onboarding.state"
    static let attemptsKey = "onboarding.attempts"
    static let lastVersionKey = "onboarding.lastLaunchedVersion"
    static let startHintSeenKey = "onboarding.legacyStartHintSeen"
    static let completedAtMillisKey = "onboarding.completedAtMillis"
    static let pendingViewedStepsKey = "onboarding.pendingViewedSteps"
    static let pendingLocationResultsKey = "onboarding.pendingLocationResults"
    static let lastReportedLocationStateKey = "funnel.lastLocationPermissionState"

    static func resolve(
        stored: String?,
        hasExistingPreferences: Bool,
        wasUpdated: Bool
    ) -> OnboardingState {
        if let stored, let state = OnboardingState(rawValue: stored) {
            return state
        }
        return hasExistingPreferences || wasUpdated ? .legacy : .pending
    }

    @discardableResult
    static func resolveAtLaunch(
        defaults: UserDefaults = .standard,
        bundle: Bundle = .main
    ) -> OnboardingState {
        let currentVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let previousVersion = defaults.string(forKey: lastVersionKey)
        let persisted = bundle.bundleIdentifier
            .flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        let gateKeys = Set([
            stateKey, attemptsKey, lastVersionKey, startHintSeenKey, completedAtMillisKey,
            pendingViewedStepsKey, pendingLocationResultsKey, lastReportedLocationStateKey
        ])
        let hasExistingPreferences = persisted.keys.contains { !gateKeys.contains($0) }
        let wasUpdated = previousVersion.map { $0 != currentVersion } ?? false
        let state = resolve(
            stored: defaults.string(forKey: stateKey),
            hasExistingPreferences: hasExistingPreferences,
            wasUpdated: wasUpdated
        )

        defaults.set(state.rawValue, forKey: stateKey)
        defaults.set(currentVersion, forKey: lastVersionKey)
        OnboardingSampleRideSeeder.initialize(
            defaults: defaults,
            onboardingState: state,
            wasUpdated: wasUpdated
        )
        return state
    }

    static func recordAttempt(defaults: UserDefaults = .standard) -> Int {
        let attempts = defaults.integer(forKey: attemptsKey) + 1
        defaults.set(attempts, forKey: attemptsKey)
        return attempts
    }

    static func completedAtMillis(defaults: UserDefaults = .standard) -> Int64? {
        guard let value = (defaults.object(forKey: completedAtMillisKey) as? NSNumber)?.int64Value,
              value > 0 else {
            return nil
        }
        return value
    }

    @MainActor
    static func complete(
        _ outcome: OnboardingOutcome,
        defaults: UserDefaults = .standard
    ) {
        complete(outcome, defaults: defaults, telemetry: TelemetryManager.shared)
    }

    static func recordStepViewed(stepIndex: Int, defaults: UserDefaults = .standard) {
        var existing = defaults.stringArray(forKey: pendingViewedStepsKey) ?? []
        let key = String(stepIndex)
        guard !existing.contains(key) else { return }
        existing.append(key)
        defaults.set(existing, forKey: pendingViewedStepsKey)
    }

    static func recordLocationPermissionResult(
        result: Week1FunnelTelemetry.LocationPermissionResult,
        background: Week1FunnelTelemetry.BackgroundLocationState,
        surface: Week1FunnelTelemetry.PermissionSurface,
        defaults: UserDefaults = .standard
    ) {
        var existing = defaults.stringArray(forKey: pendingLocationResultsKey) ?? []
        existing.append("\(result.rawValue)|\(background.rawValue)|\(surface.rawValue)")
        defaults.set(existing, forKey: pendingLocationResultsKey)
        defaults.set("\(result.rawValue)|\(background.rawValue)", forKey: lastReportedLocationStateKey)
    }

    @MainActor
    static func complete(
        _ outcome: OnboardingOutcome,
        defaults: UserDefaults,
        telemetry: OnboardingTelemetryClient,
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        // Request first. A process death here leaves onboarding pending, and the seeder refuses to
        // run until a later completion marks the gate done.
        OnboardingSampleRideSeeder.request(defaults: defaults)
        defaults.set(outcome.analyticsOptIn, forKey: "enableTelemetry")
        telemetry.updateLocalConsent(outcome.analyticsOptIn)

        let pendingSteps = (defaults.stringArray(forKey: pendingViewedStepsKey) ?? [])
            .compactMap { Int($0) }
        for index in pendingSteps {
            if let step = Week1FunnelTelemetry.OnboardingStep(rawValue: index) {
                telemetry.trackOnboardingStepViewed(step: step.id, stepIndex: step.rawValue, defaults: defaults)
            }
        }
        let pendingLocations = defaults.stringArray(forKey: pendingLocationResultsKey) ?? []
        for entry in pendingLocations {
            let parts = entry.split(separator: "|").map(String.init)
            if parts.count == 3,
               let result = Week1FunnelTelemetry.LocationPermissionResult(rawValue: parts[0]),
               let background = Week1FunnelTelemetry.BackgroundLocationState(rawValue: parts[1]),
               let surface = Week1FunnelTelemetry.PermissionSurface(rawValue: parts[2]) {
                telemetry.trackLocationPermissionResult(result: result, background: background, surface: surface)
            }
        }
        defaults.removeObject(forKey: pendingViewedStepsKey)
        defaults.removeObject(forKey: pendingLocationResultsKey)

        telemetry.trackOnboardingCompleted(outcome)
        if defaults.object(forKey: completedAtMillisKey) == nil {
            defaults.set(NSNumber(value: nowMillis), forKey: completedAtMillisKey)
        }
        defaults.set(OnboardingState.done.rawValue, forKey: stateKey)
        if defaults === UserDefaults.standard {
            Task { await WeeklyRecapScheduler.refresh() }
        }
    }

    static func shouldShowStartRideHint(state: OnboardingState, hintAlreadySeen: Bool) -> Bool {
        state == .legacy && !hintAlreadySeen
    }
}

enum AnalyticsDefault {
    static let onEverywhere = false

    private static let consentRequired: Set<String> = [
        "AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE",
        "IT", "LV", "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE",
        "IS", "LI", "NO", "GB", "CH"
    ]

    static func startsOn(primaryCountryCode: String?, localeCountryCode: String?) -> Bool {
        if onEverywhere { return true }
        let country = normalized(primaryCountryCode) ?? normalized(localeCountryCode)
        guard let country else { return false }
        return !consentRequired.contains(country)
    }

    private static func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.isEmpty ? nil : normalized
    }
}

enum OnboardingSetupPrimaryAction: Equatable {
    case requestLocationPermission
    case finishOnboarding
}

enum OnboardingLocationCardPresentation: Equatable {
    case granted(statusKey: String)
    case promptPending
    case declined

    var isGranted: Bool {
        if case .granted = self { return true }
        return false
    }

    var isDeclined: Bool {
        self == .declined
    }

    var statusKey: String? {
        switch self {
        case .granted(let key): key
        case .declined: "Declined"
        case .promptPending: nil
        }
    }

    var actionTitleKey: String? {
        switch self {
        case .granted: nil
        case .promptPending: "Allow location"
        case .declined: "Open Settings"
        }
    }
}

enum OnboardingSetupPolicy {
    static func isLocationGranted(_ status: CLAuthorizationStatus) -> Bool {
        status == .authorizedAlways || status == .authorizedWhenInUse
    }

    static func isLocationDeclined(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }

    static func primaryActionTitleKey(locationStatus: CLAuthorizationStatus) -> String {
        locationStatus == .notDetermined ? "Allow location" : "Start my first ride"
    }

    static func primaryTapAction(locationStatus: CLAuthorizationStatus) -> OnboardingSetupPrimaryAction {
        locationStatus == .notDetermined ? .requestLocationPermission : .finishOnboarding
    }

    static func shouldShowSecondaryContinue(locationStatus: CLAuthorizationStatus) -> Bool {
        !isLocationGranted(locationStatus)
    }

    static func locationCardPresentation(locationStatus: CLAuthorizationStatus) -> OnboardingLocationCardPresentation {
        switch locationStatus {
        case .authorizedAlways:
            .granted(statusKey: "Always allowed")
        case .authorizedWhenInUse:
            .granted(statusKey: "Allowed while using")
        case .denied, .restricted:
            .declined
        case .notDetermined:
            .promptPending
        @unknown default:
            .promptPending
        }
    }
}

