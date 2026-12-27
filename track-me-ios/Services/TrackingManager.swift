import Foundation
import CoreLocation
import SwiftUI
import SwiftData
import UIKit
import UserNotifications

enum TrackingState: Int {
    case idle
    case tracking
    case paused
    case gpsLost
    case storageLow   // appended last: keep raw values stable for persistence
}

/// CLLocationManager settings that define a recorded ride session.
///
/// Keeping this descriptor separate from the framework object makes the
/// reliability invariants testable without requiring a physical device.
struct LocationSessionConfig {
    var desiredAccuracy: CLLocationAccuracy = kCLLocationAccuracyBest
    var distanceFilter: CLLocationDistance = 2
    var allowsBackgroundLocationUpdates = true
    var showsBackgroundLocationIndicator = true
    var activityType: CLActivityType = .fitness
    /// TrackMe owns pause detection; Core Location must not silently stop the stream.
    var pausesLocationUpdatesAutomatically = false

    static let recordingRide = LocationSessionConfig()
}

/// Admission boundary between Core Location delivery and Tracking V2.
///
/// iOS may legitimately deliver ride-owned fixes minutes late after suspending the app. Their age
/// is not a reason to discard them; ownership, coordinate validity and monotonic ordering are.
nonisolated enum TrackingV2LocationAdmissionPolicy {
    static let futureTolerance: TimeInterval = 1
    static let sessionStartTolerance: TimeInterval = 1

    static func accepts(
        timestamp: Date,
        coordinate: CLLocationCoordinate2D,
        horizontalAccuracy: CLLocationAccuracy,
        eligibleAfter: Date,
        lastAcceptedAt: Date?,
        now: Date
    ) -> Bool {
        guard horizontalAccuracy.isFinite,
              horizontalAccuracy >= 0,
              CLLocationCoordinate2DIsValid(coordinate),
              timestamp.timeIntervalSince(now) <= futureTolerance,
              timestamp >= eligibleAfter.addingTimeInterval(-sessionStartTolerance) else {
            return false
        }
        if let lastAcceptedAt, timestamp <= lastAcceptedAt { return false }
        return true
    }
}

@Observable
class TrackingManager: NSObject, CLLocationManagerDelegate {
    static let shared = TrackingManager()
    private static let activeRideKey = "activeRideId"

    private let locationManager = CLLocationManager()

    /// SCOPE_1.8.7 §6.1.6 #28 — the cached last fix, for the pre-ride sunset line.
    ///
    /// `CLLocationManager.location` is whatever iOS already had; reading it starts **no new
    /// request, no new subscription and asks for no new permission**. That distinction is the whole
    /// reason sunset ships while weather and AQI (#29, #30) are deferred, and a convenience
    /// wrapper that quietly began updating would undo it.
    ///
    /// Nil when location has never been authorised or iOS has no recent fix — in which case the
    /// caller shows nothing, which is correct: a sunset computed from a default map position is a
    /// false fact stated confidently.
    var cachedCoarseLocation: CLLocationCoordinate2D? {
        guard locationManager.authorizationStatus == .authorizedAlways
                || locationManager.authorizationStatus == .authorizedWhenInUse else { return nil }
        return locationManager.location?.coordinate
    }
    private let motionSensor = MotionSensorManager()
    private let v2Session = TrackingV2Session()
    private let v2Pedometer = TrackingV2Pedometer()
    private var trackingAlgorithmVersion = 2
    private var v2LocationEligibleAfter = Date.distantPast
    private var lastAcceptedV2LocationTimestamp: Date?
    private var lastV2RawLocation: CLLocation?
    private var lastV2DisplayCoordinate: CLLocationCoordinate2D?
    private var lastGpsPauseTelemetryDate: Date = .distantPast
    private var lastGpsResumeTelemetryDate: Date = .distantPast

    // TASK-369 / TASK-371..373: Dwell detector & continuous trip chaining engine
    private let dwellDetector = DwellDetector()
    var isStandbyActive: Bool = false
    var isCurrentRideAutoStarted: Bool = false
    private var standbyStartedAt: Date?
    private var standbyExpiresAt: Date?
    private var standbyTimeoutTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private var lifecycleObservers: [NSObjectProtocol] = []

    private var isLiveShareBlockingDwell: Bool {
        LiveSharingManager.shared.isActive || LiveSharingManager.shared.isStarting
    }

    private func syncDwellDetectorPreferences() {
        let defaults = UserDefaults.standard
        let legacyEnabled = defaults.bool(forKey: "autoTripChainingEnabled")
        dwellDetector.isAutoTripChainingEnabled = legacyEnabled
        if defaults.object(forKey: HandsFreePreferencesMigration.autoCompleteEnabledKey) != nil {
            dwellDetector.autoCompleteEnabledOverride = defaults.bool(forKey: HandsFreePreferencesMigration.autoCompleteEnabledKey)
        } else {
            dwellDetector.autoCompleteEnabledOverride = nil
        }
        if defaults.object(forKey: HandsFreePreferencesMigration.standbyAutoStartEnabledKey) != nil {
            dwellDetector.standbyAutoStartEnabledOverride = defaults.bool(forKey: HandsFreePreferencesMigration.standbyAutoStartEnabledKey)
        } else {
            dwellDetector.standbyAutoStartEnabledOverride = nil
        }
        let dwellMins = defaults.integer(forKey: "autoEndDwellMinutes")
        dwellDetector.autoEndDwellMinutes = dwellMins > 0 ? dwellMins : HandsFreePreferencesMigration.defaultUnsetDwellMinutes
        dwellDetector.isAutoEndCropDwellEnabled = defaults.object(forKey: "autoEndCropDwellEnabled") as? Bool ?? true
        dwellDetector.isWalkDepartureEnabled = FeatureFlagsManager.shared.isEnabled(.rxWalkDeparture)
        dwellDetector.isFootPersona = selectedPersona == .run || selectedPersona == .walk
    }

    static let gpsLossTimeout: TimeInterval = 10.0
    static let stationaryGpsLossTimeout: TimeInterval = 45.0
    static let gpsPauseTelemetryDebounce: TimeInterval = 60.0

    // State exposed to SwiftUI
    var state: TrackingState = .idle
    var currentRideId: UUID?
    var points: [CLLocation] = []
    var gpsAccuracyMeters: Double? = nil
    var rideStartTime: Date? = nil
    var currentSpeed: Double = 0.0
    var totalDistance: Double = 0.0
    var maxSpeedMps: Double = 0.0
    var durationInMillis: TimeInterval = 0
    var elapsedDurationInMillis: TimeInterval = 0

    // §6.1.1 #4. When the rider stopped moving, and whether this ride has already been asked about.
    // Not persisted: a ride restored after a termination has by definition not been asked yet, and
    // re-asking a rider whose phone died is the least of what has gone wrong for them.
    private var stillnessStartedAt: Date?
    private var forgottenRideAsked = false
    var selectedPersona: RidePersona = .auto
    var isAutoPaused: Bool = false
    var isThrottled: Bool { isGpsThrottled }
    private var isGpsThrottled: Bool = false
    var timeSinceLastGps: TimeInterval = 0
    var lastGpsTimestamp: Date?
    var isGpsLostWarningActive: Bool {
        let isStationary = isAutoPaused || motionSensor.isDeviceStationary()
        if HandsFreeReliabilityPolicy.shouldSuppressGpsLost(
            isGpsThrottled: isGpsThrottled,
            isStationary: isStationary
        ) {
            return false
        }
        if state == .gpsLost { return true }
        guard state == .tracking else { return false }
        let timeout = isStationary ? Self.stationaryGpsLossTimeout : Self.gpsLossTimeout
        return timeSinceLastGps > timeout
    }
    var showLocationDeniedRecovery = false
    
    private static let askedAlwaysKey = "hasRequestedAlwaysUpgrade"
    private var hasAskedAlways: Bool {
        get { UserDefaults.standard.bool(forKey: Self.askedAlwaysKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.askedAlwaysKey) }
    }

    private var mappedAuth: LocationAuth {
        switch locationManager.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .authorizedWhenInUse: return .whenInUse
        case .authorizedAlways: return .always
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .notDetermined
        }
    }

    private var timer: Timer?
    private var pendingTrackingStart = false
    private var storageWarningShown = false
    private var lastStorageCheck = Date.distantPast
    private var skipsNextDistanceSegmentAfterManualPause = false
    private let liveShareIntervalTracker = LiveShareIntervalTracker()

    // TASK-445: week-1 funnel tracking state
    private static let lastNotificationStateKey = "funnel.lastNotificationPermissionState"
    private var awaitingWhenInUseDialog = false
    private var awaitingAlwaysDialog = false
    private var alwaysDialogSettleTask: Task<Void, Never>?
    private var rideStartTapUptime: TimeInterval = 0
    private var hasEmittedRideFixOutcome = false
    private var isCurrentRideFirstRide = false

    private func isOnboardingFinished() -> Bool {
        UserDefaults.standard.string(forKey: OnboardingGate.stateKey) != OnboardingState.pending.rawValue
    }

    /// How long the app must have been active before an unanswered Always prompt counts as "Keep
    /// Only While Using". Long enough for a "Change to Always Allow" callback to land first, and
    /// for a prompt requested at the same moment to take the app out of `.active`.
    static let alwaysDialogSettleDelay: Duration = .seconds(1)

    private func scheduleAlwaysDialogResolution() {
        guard awaitingAlwaysDialog else { return }
        alwaysDialogSettleTask?.cancel()
        alwaysDialogSettleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.alwaysDialogSettleDelay)
            guard !Task.isCancelled else { return }
            self?.resolvePendingAlwaysDialogIfNeeded()
        }
    }

    private func resolvePendingAlwaysDialogIfNeeded() {
        let decision = Week1FunnelTelemetry.pendingAlwaysDialogDecision(
            awaitingAlwaysDialog: awaitingAlwaysDialog,
            appIsActive: UIApplication.shared.applicationState == .active,
            isOnboardingFinished: isOnboardingFinished(),
            status: locationManager.authorizationStatus,
            accuracy: locationManager.accuracyAuthorization,
            hasAskedAlways: hasAskedAlways
        )
        guard case .resolve(let resolution) = decision else { return }
        awaitingAlwaysDialog = false
        guard let resolution else { return }
        UserDefaults.standard.set(resolution.stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
        TelemetryManager.shared.trackLocationPermissionResult(
            result: resolution.result,
            background: resolution.background,
            surface: resolution.surface
        )
    }

    private func checkSettingsReturnPermissions() {
        guard isOnboardingFinished() else { return }
        if !awaitingWhenInUseDialog && !awaitingAlwaysDialog,
           let classified = Week1FunnelTelemetry.classifyLocationPermission(
               status: locationManager.authorizationStatus,
               accuracy: locationManager.accuracyAuthorization,
               hasAskedAlways: hasAskedAlways
           ) {
            let stateKey = "\(classified.result.rawValue)|\(classified.background.rawValue)"
            let prev = UserDefaults.standard.string(forKey: OnboardingGate.lastReportedLocationStateKey)
            if let prev, prev != stateKey {
                UserDefaults.standard.set(stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
                TelemetryManager.shared.trackLocationPermissionResult(
                    result: classified.result,
                    background: classified.background,
                    surface: .settingsReturn
                )
            } else if prev == nil {
                UserDefaults.standard.set(stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
            }
        }
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard settings.authorizationStatus != .notDetermined else { return }
            let granted = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
            let current: Week1FunnelTelemetry.NotificationPermissionResult = granted ? .granted : .denied
            let prev = UserDefaults.standard.string(forKey: Self.lastNotificationStateKey)
            if let prev, prev != current.rawValue {
                UserDefaults.standard.set(current.rawValue, forKey: Self.lastNotificationStateKey)
                TelemetryManager.shared.trackNotificationPermissionResult(
                    result: current,
                    surface: .settingsReturn
                )
            } else if prev == nil {
                UserDefaults.standard.set(current.rawValue, forKey: Self.lastNotificationStateKey)
            }
        }
    }

    private func emitRideFirstFixIfNeeded(accuracyMeters: Double) {
        guard !hasEmittedRideFixOutcome else { return }
        hasEmittedRideFixOutcome = true
        let waitMillis = max(0, (ProcessInfo.processInfo.systemUptime - rideStartTapUptime) * 1000.0)
        TelemetryManager.shared.trackRideFirstFix(
            waitMillis: waitMillis,
            accuracyMeters: accuracyMeters,
            isFirstRide: isCurrentRideFirstRide
        )
    }

    private func emitRideNoFixIfNeeded() {
        guard currentRideId != nil, !hasEmittedRideFixOutcome else { return }
        hasEmittedRideFixOutcome = true
        let waitedMillis = max(0, (ProcessInfo.processInfo.systemUptime - rideStartTapUptime) * 1000.0)
        TelemetryManager.shared.trackRideNoFix(
            waitedMillis: waitedMillis,
            isFirstRide: isCurrentRideFirstRide
        )
    }

    @MainActor
    func noteLiveShareWillStart() {
        dwellDetector.reset()
        if isStandbyActive || dwellDetector.state == .standbyWaitingForNextTrip {
            stopStandby()
        }
    }

    @MainActor
    func noteLiveShareStarted(at date: Date = Date()) {
        dwellDetector.reset()
        if isStandbyActive || dwellDetector.state == .standbyWaitingForNextTrip {
            stopStandby()
        }
        liveShareIntervalTracker.markLiveShareStarted(at: date, activeRideId: currentRideId)
    }

    @MainActor
    func noteLiveShareEnded(at date: Date = Date()) {
        liveShareIntervalTracker.markLiveShareEnded(at: date)
    }

    @MainActor
    func stopStandby() {
        standbyTimeoutTimer?.invalidate()
        standbyTimeoutTimer = nil
        standbyStartedAt = nil
        standbyExpiresAt = nil
        HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
        let wasStandby = isStandbyActive || dwellDetector.state == .standbyWaitingForNextTrip
        isStandbyActive = false
        dwellDetector.reset()
        guard wasStandby else { return }
        if state == .idle {
            locationManager.stopUpdatingLocation()
            motionSensor.stopListening()
            let keepBackgroundForGroup = GroupRideManager.shared.state.isActive
            locationManager.allowsBackgroundLocationUpdates = keepBackgroundForGroup
            locationManager.showsBackgroundLocationIndicator = keepBackgroundForGroup
            GroupRideManager.shared.refreshLocationSource()
        }
    }

    /// Enforces the persisted 2-hour standby expiry timestamp on every wake (run-loop timer,
    /// Core Location callback, app lifecycle transition, significant time change, or cold launch).
    /// iOS can suspend main-run-loop timers while backgrounded, so persisting the deadline ensures
    /// standby location tracking is torn down as soon as the app is next scheduled.
    @MainActor
    @discardableResult
    func enforceStandbyExpiryIfNeeded(now: Date = Date()) -> Bool {
        let expiresAt = standbyExpiresAt ?? HandsFreeReliabilityPolicy.persistedStandbyExpiry()
        guard HandsFreeReliabilityPolicy.isStandbyExpired(expiresAt: expiresAt, now: now) else {
            return false
        }
        standbyExpiresAt = nil
        HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
        if isStandbyActive || dwellDetector.state == .standbyWaitingForNextTrip {
            stopStandby()
        } else if state == .idle {
            standbyTimeoutTimer?.invalidate()
            standbyTimeoutTimer = nil
            standbyStartedAt = nil
            locationManager.stopUpdatingLocation()
            motionSensor.stopListening()
            let keepBackgroundForGroup = GroupRideManager.shared.state.isActive
            locationManager.allowsBackgroundLocationUpdates = keepBackgroundForGroup
            locationManager.showsBackgroundLocationIndicator = keepBackgroundForGroup
            GroupRideManager.shared.refreshLocationSource()
        }
        return true
    }

    @MainActor
    private func scheduleStandbyTimeout() {
        standbyTimeoutTimer?.invalidate()
        let maxWindow = max(1, dwellDetector.maxStandbyWindow)
        let checkInterval = min(60.0, maxWindow)
        // Main-run-loop timer enforces expiry promptly while the app is foregrounded or awake;
        // because iOS may suspend timers in the background, the persisted `standbyExpiresAt`
        // timestamp is also checked on every Core Location and UIApplication lifecycle wake.
        let timer = Timer(timeInterval: checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.isStandbyActive || self.dwellDetector.state == .standbyWaitingForNextTrip else {
                    self.standbyTimeoutTimer?.invalidate()
                    self.standbyTimeoutTimer = nil
                    return
                }
                self.enforceStandbyExpiryIfNeeded()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        standbyTimeoutTimer = timer
    }

    @MainActor
    private func enterStandby(anchorCoordinate: CLLocationCoordinate2D?, trigger: String) {
        guard !isLiveShareBlockingDwell else { return }
        let now = Date()
        let expiresAt = HandsFreeReliabilityPolicy.standbyExpiryDate(
            startedAt: now,
            maxWindow: dwellDetector.maxStandbyWindow
        )
        standbyStartedAt = now
        standbyExpiresAt = expiresAt
        HandsFreeReliabilityPolicy.persistStandbyExpiry(expiresAt)
        dwellDetector.transitionToStandby(lastAnchorCoordinate: anchorCoordinate, now: now)
        isStandbyActive = true
        scheduleStandbyTimeout()

        // Step down location manager to low-power standby (100m accuracy, 25m distance filter)
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.distanceFilter = 25.0
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.startUpdatingLocation()

        let timeoutMinutes = max(1, Int(dwellDetector.maxStandbyWindow / 60.0))
        TelemetryManager.shared.trackHandsFreeStandbyArmed(
            trigger: trigger,
            timeoutMinutes: timeoutMinutes
        )
    }

    /// TASK-372: Arms 2-hour low-power standby from Home discovery banner without starting a ride.
    /// Does not trigger permission prompts; returns false if location permission is not yet granted.
    @MainActor
    @discardableResult
    func armStandbyFromHome() -> Bool {
        guard state == .idle, currentRideId == nil else { return false }
        guard mappedAuth == .always || mappedAuth == .whenInUse else { return false }
        guard !isLiveShareBlockingDwell else { return false }
        HandsFreePreferencesMigration.setHandsFreeEnabled(true)
        syncDwellDetectorPreferences()
        guard dwellDetector.isAutoTripChainingEnabled else { return false }
        enterStandby(anchorCoordinate: locationManager.location?.coordinate, trigger: "home_opt_in")
        return true
    }

    @MainActor
    private func handleDefaultsChanged() {
        syncDwellDetectorPreferences()
        if !dwellDetector.isAutoTripChainingEnabled {
            if isStandbyActive || dwellDetector.state == .standbyWaitingForNextTrip {
                stopStandby()
            } else {
                dwellDetector.reset()
            }
        }
    }

    override init() {
        super.init()
        locationManager.delegate = self
        let config = LocationSessionConfig.recordingRide
        locationManager.desiredAccuracy = config.desiredAccuracy
        locationManager.distanceFilter = config.distanceFilter
        locationManager.allowsBackgroundLocationUpdates = config.allowsBackgroundLocationUpdates
        locationManager.showsBackgroundLocationIndicator = config.showsBackgroundLocationIndicator
        // TrackMe records a continuous ride; do NOT let Core Location pause the
        // stream on its own judgement — it often fails to auto-resume, silently
        // truncating a ride in the background. We stop updates explicitly in
        // stopTracking()/enterStorageLowState(). activityType tunes the location
        // engine for human-powered movement (parity with Android's continuous FGS).
        locationManager.activityType = config.activityType
        locationManager.pausesLocationUpdatesAutomatically = config.pausesLocationUpdatesAutomatically

        // Rehydrate any persisted standby deadline across process termination/relaunch and
        // immediately tear down stale standby streams if already expired.
        if let persistedExpiry = HandsFreeReliabilityPolicy.persistedStandbyExpiry() {
            standbyExpiresAt = persistedExpiry
            if HandsFreeReliabilityPolicy.isStandbyExpired(expiresAt: persistedExpiry, now: Date()) {
                standbyExpiresAt = nil
                HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
                locationManager.stopUpdatingLocation()
                locationManager.allowsBackgroundLocationUpdates = false
                locationManager.showsBackgroundLocationIndicator = false
            }
        }

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleDefaultsChanged()
            }
        }

        let lifecycleNames: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification,
            UIApplication.willEnterForegroundNotification,
            UIApplication.didEnterBackgroundNotification,
            UIApplication.significantTimeChangeNotification
        ]
        lifecycleObservers = lifecycleNames.map { name in
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.enforceStandbyExpiryIfNeeded()
                    if name == UIApplication.didBecomeActiveNotification {
                        self?.scheduleAlwaysDialogResolution()
                    } else if name == UIApplication.willEnterForegroundNotification {
                        self?.checkSettingsReturnPermissions()
                    }
                }
            }
        }
    }

    static func activityType(for persona: RidePersona) -> CLActivityType {
        switch persona {
        case .bikeDrive, .carDrive:
            .automotiveNavigation
        case .cycling:
            .otherNavigation
        case .auto, .walk, .run:
            .fitness
        }
    }

    private func requestAlwaysUpgradeIfAppropriate() {
        guard LocationStartDecision.shouldRequestAlwaysUpgrade(
                status: mappedAuth, hasAskedAlways: hasAskedAlways) else { return }
        hasAskedAlways = true
        awaitingAlwaysDialog = true
        locationManager.requestAlwaysAuthorization()
    }

    private func offerDeniedRecovery() {
        showLocationDeniedRecovery = true
    }

    func startTracking(persona: RidePersona = .auto) {
        selectedPersona = persona
        switch LocationStartDecision.action(for: mappedAuth) {
        case .requestWhenInUse:
            pendingTrackingStart = true
            awaitingWhenInUseDialog = true
            locationManager.requestWhenInUseAuthorization()
        case .begin:
            beginTracking()
            requestAlwaysUpgradeIfAppropriate()
        case .deniedRecovery:
            pendingTrackingStart = false
            selectedPersona = .auto
            offerDeniedRecovery()
        }
    }

    /// Starts a ride only when the command can complete without presenting permission UI.
    ///
    /// App Intents execute while another app may own the screen. Asking for location permission
    /// from that background execution would neither be headless nor reliably actionable, so Siri
    /// reports the command as unavailable until the rider has granted permission in TrackMe. The
    /// voice path also suppresses the normal tracking-notification permission request.
    @MainActor
    @discardableResult
    func startTrackingFromVoice(persona: RidePersona) -> Bool {
        guard state == .idle, currentRideId == nil else { return false }
        guard mappedAuth == .whenInUse || mappedAuth == .always else { return false }

        // Do not call startTracking here: its normal in-app path may request the Always upgrade.
        // Siri must never present permission UI over the rider's navigation app.
        selectedPersona = persona
        beginTracking(allowsPermissionPrompts: false)
        let didStart = state != .idle && currentRideId != nil
        if !didStart {
            selectedPersona = .auto
        }
        return didStart
    }

    /// TASK-468: what a Live ride join checks before it reserves a seat (`LiveRideJoinCoordinator`).
    var locationAuthorization: LocationAuth { mappedAuth }
    var hasFullAccuracyLocation: Bool { locationManager.accuracyAuthorization == .fullAccuracy }

    /// TASK-468: starts the recorder for a joined Live ride. The join asked for location first, so
    /// this never prompts for it; it reports whether recording started, so a failed start leaves
    /// the session (Android releases the seat when its recorder service doesn't start).
    @discardableResult
    func startTrackingForLiveRide(persona: RidePersona) -> Bool {
        guard state == .idle, currentRideId == nil else { return false }
        guard mappedAuth == .whenInUse || mappedAuth == .always else { return false }
        selectedPersona = persona
        beginTracking()
        requestAlwaysUpgradeIfAppropriate()
        let didStart = state != .idle && currentRideId != nil
        if !didStart {
            selectedPersona = .auto
        }
        return didStart
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        enforceStandbyExpiryIfNeeded()
        if isOnboardingFinished(),
           let classified = Week1FunnelTelemetry.classifyLocationPermission(
               status: manager.authorizationStatus,
               accuracy: manager.accuracyAuthorization,
               hasAskedAlways: hasAskedAlways
           ) {
            let stateKey = "\(classified.result.rawValue)|\(classified.background.rawValue)"
            if awaitingWhenInUseDialog || awaitingAlwaysDialog {
                awaitingWhenInUseDialog = false
                awaitingAlwaysDialog = false
                UserDefaults.standard.set(stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
                TelemetryManager.shared.trackLocationPermissionResult(
                    result: classified.result,
                    background: classified.background,
                    surface: .start
                )
            } else {
                let prev = UserDefaults.standard.string(forKey: OnboardingGate.lastReportedLocationStateKey)
                if let prev, prev != stateKey {
                    UserDefaults.standard.set(stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
                    TelemetryManager.shared.trackLocationPermissionResult(
                        result: classified.result,
                        background: classified.background,
                        surface: .settingsReturn
                    )
                } else if prev == nil {
                    UserDefaults.standard.set(stateKey, forKey: OnboardingGate.lastReportedLocationStateKey)
                }
            }
        }
        if GroupRideManager.shared.state.isActive,
           mappedAuth == .denied || mappedAuth == .restricted {
            GroupRideManager.shared.updateLatestLocation(nil, moving: false, riding: currentRideId != nil)
        }
        guard pendingTrackingStart else { return }
        switch mappedAuth {
        case .whenInUse, .always:
            beginTracking()
            requestAlwaysUpgradeIfAppropriate()
        case .denied, .restricted:
            pendingTrackingStart = false
            selectedPersona = .auto
            offerDeniedRecovery()
        case .notDetermined:
            break
        }
    }

    static func shouldRearmOnInvoluntaryPause(state: TrackingState) -> Bool {
        state == .tracking || state == .gpsLost
    }

    /// Core Location paused updates despite pausesLocationUpdatesAutomatically = false
    /// (defensive: should be rare). If we're mid-ride, immediately re-arm the stream
    /// so the ride doesn't silently flat-line. Do NOT change TrackingState here — this
    /// is an involuntary system pause, not a user pause; the ride is still "tracking".
    func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        if enforceStandbyExpiryIfNeeded() { return }
        guard Self.shouldRearmOnInvoluntaryPause(state: state) else { return }
        if HandsFreeReliabilityPolicy.shouldWaitForMotionAfterPause(
            autoPaused: isAutoPaused, motionStationary: motionSensor.isDeviceStationary(),
            hasSample: motionSensor.currentEnergy != nil
        ) {
            // Arm the existing motion wake path even when the OS pauses before throttling.
            setStationaryThrottled(true)
            return
        }
        let now = Date()
        if HandsFreeReliabilityPolicy.shouldReportGpsPause(now: now, previous: lastGpsPauseTelemetryDate) {
            lastGpsPauseTelemetryDate = now
            TelemetryManager.shared.trackLocationUpdatesPaused()
        }
        manager.startUpdatingLocation()
    }

    func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
        if enforceStandbyExpiryIfNeeded() { return }
        // DidUpdateLocations resumes naturally. Telemetry is debounced to avoid rapid flapping.
        let now = Date()
        if now.timeIntervalSince(lastGpsResumeTelemetryDate) >= Self.gpsPauseTelemetryDebounce {
            lastGpsResumeTelemetryDate = now
            TelemetryManager.shared.trackLocationUpdatesResumed()
        }
    }

    private func beginTracking(allowsPermissionPrompts: Bool = true) {
        pendingTrackingStart = false

        // Refuse to start if the device can't reliably persist points.
        if StorageHealthMonitor.isLowStorage() {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("Not enough free storage to start tracking. Free up space and try again."),
                style: .error
            )
            return
        }

        standbyTimeoutTimer?.invalidate()
        standbyTimeoutTimer = nil
        standbyStartedAt = nil
        standbyExpiresAt = nil
        HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
        isStandbyActive = false
        isCurrentRideAutoStarted = false
        syncDwellDetectorPreferences()
        dwellDetector.reset()
        let recordingConfig = LocationSessionConfig.recordingRide
        locationManager.desiredAccuracy = recordingConfig.desiredAccuracy
        locationManager.distanceFilter = recordingConfig.distanceFilter
        locationManager.allowsBackgroundLocationUpdates = recordingConfig.allowsBackgroundLocationUpdates
        locationManager.showsBackgroundLocationIndicator = recordingConfig.showsBackgroundLocationIndicator
        locationManager.pausesLocationUpdatesAutomatically = recordingConfig.pausesLocationUpdatesAutomatically
        isGpsThrottled = false

        locationManager.activityType = Self.activityType(for: selectedPersona)
        let rideStartTime = Date()
        self.rideStartTime = rideStartTime
        self.gpsAccuracyMeters = nil
        lastGpsPauseTelemetryDate = .distantPast
        let newRide = Ride(
            startTime: rideStartTime,
            title: RideTitleGenerator.make(
                startTime: rideStartTime,
                persona: selectedPersona,
                maxSpeedKmh: nil
            )
        )
        newRide.persona = selectedPersona.rawValue
        newRide.trackingAlgorithmVersion = 2
        trackingAlgorithmVersion = 2
        v2Session.reset(persona: selectedPersona)
        v2Pedometer.stop()
        v2Pedometer.start(persona: selectedPersona)
        v2LocationEligibleAfter = rideStartTime
        lastAcceptedV2LocationTimestamp = nil
        lastV2RawLocation = nil
        lastV2DisplayCoordinate = nil
        newRide.applyAggregate(RideAggregateSnapshot.live(
            distanceMeters: 0, movingDurationMillis: 0, maxSpeedMps: 0, pointCount: 0
        ))
        newRide.startZoneId = TimeZone.current.identifier
        // TASK-232: was a group live when this ride began? A marker and a count, never a group id
        // and never a name — see Ride's note. The roster may not have synced yet at start, so an
        // empty one stores no count rather than a zero, and finalisation widens it if a session is
        // still live then.
        let groupAtStart = GroupRideManager.shared.state
        newRide.wasGroupRide = groupAtStart.isActive
        newRide.groupRiderCount = groupAtStart.isActive && groupAtStart.memberCount > 0
            ? groupAtStart.memberCount
            : nil
        currentRideId = newRide.id
        UserDefaults.standard.set(newRide.id.uuidString, forKey: Self.activeRideKey)
        rideStartTapUptime = ProcessInfo.processInfo.systemUptime
        hasEmittedRideFixOutcome = false
        isCurrentRideFirstRide = !DataRepository.shared.hasCompletedRealRide()
        liveShareIntervalTracker.beginRide(rideId: newRide.id)
        if LiveSharingManager.shared.isActive {
            liveShareIntervalTracker.markLiveShareStarted(
                at: LiveSharingManager.shared.sessionStartTime ?? rideStartTime,
                activeRideId: newRide.id
            )
        }
        GroupRideManager.shared.refreshLocationSource()

        // Reset live state for a fresh ride.
        storageWarningShown = false
        lastStorageCheck = Date.distantPast
        setStationaryThrottled(false)
        state = .tracking
        points.removeAll(keepingCapacity: false)
        currentSpeed = 0.0
        totalDistance = 0.0
        maxSpeedMps = 0.0
        durationInMillis = 0
        elapsedDurationInMillis = 0
        skipsNextDistanceSegmentAfterManualPause = false
        timeSinceLastGps = 0
        lastGpsTimestamp = Date()

        TelemetryManager.shared.trackRideStarted()

        // Save initially on main thread
        DispatchQueue.main.async {
            if DataRepository.shared.saveRide(newRide) {
                // Selection and permission attempts are intentionally not persisted. This changes
                // only after the recording row commits locally.
                DashboardPersonaPreference.recordCommittedStart(newRide.ridePersona)
            }
        }

        startLocationUpdatesAndTimer(allowsPermissionPrompts: allowsPermissionPrompts)
        RideActivityManager.shared.startActivity(rideId: newRide.id.uuidString, startedAt: rideStartTime)
    }

    /// Shared session bring-up used by both a fresh ride and a restored one.
    private func startLocationUpdatesAndTimer(allowsPermissionPrompts: Bool = true) {
        locationManager.startUpdatingLocation()
        if MotionSensorManager.isMotionFusionEnabled {
            motionSensor.startListening()
        }
        if allowsPermissionPrompts {
            requestTrackingNotification()
        }
        startDurationTimer()
    }

    /// Pushes current stats to the Live Activity. The anchor is recomputed as
    /// `now - elapsed` so the auto-ticking timer excludes paused time. Throttled
    /// unless `force` (used for pause/resume/GPS state transitions).
    private func updateLiveActivity(force: Bool = false) {
        let elapsed = durationInMillis / 1000
        RideActivityManager.shared.update(
            startedAt: Date().addingTimeInterval(-elapsed),
            distanceMeters: totalDistance,
            speedMps: currentSpeed,
            isPaused: state == .paused || state == .storageLow || isAutoPaused,
            isGpsLost: state == .gpsLost,
            pausedElapsed: elapsed,
            force: force
        )
    }

    /// Parks the ride when the device is critically low on storage: stops
    /// location updates (battery + no useless points), freezes duration (the
    /// timer only accumulates for `.tracking`/`.gpsLost`), and tells the user.
    /// Internal so the repository can route a disk-full write failure here too.
    func enterStorageLowState() {
        v2Session.pause()
        v2Pedometer.stop()
        guard !(state == .storageLow && storageWarningShown) else { return }
        storageWarningShown = true
        state = .storageLow
        currentSpeed = 0.0
        locationManager.stopUpdatingLocation()
        if LiveSharingManager.shared.isActive {
            let pausedRefLoc = trackingAlgorithmVersion == 2
                ? (lastV2DisplayCoordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) } ?? lastV2RawLocation ?? points.last)
                : points.last
            LiveSharingManager.shared.updateTrackingLocation(
                pausedRefLoc,
                isPaused: true,
                pauseReason: "manual"
            )
        }

        let content = UNMutableNotificationContent()
        content.title = LocalizationHelper.localized("Storage almost full")
        content.body = LocalizationHelper.localized("Tracking is paused. Free device storage, then resume in TrackMe.")
        content.sound = nil
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "StorageLow", content: content, trigger: nil)
        )

        ToastManager.shared.show(
            message: LocalizationHelper.localized("Storage almost full. Tracking is paused. Free device storage, then resume in TrackMe."),
            style: .error
        )
        updateLiveActivity(force: true)
    }

    private func requestTrackingNotification() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let wasNotDetermined = settings.authorizationStatus == .notDetermined
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                if wasNotDetermined {
                    let result: Week1FunnelTelemetry.NotificationPermissionResult = granted ? .granted : .denied
                    UserDefaults.standard.set(result.rawValue, forKey: Self.lastNotificationStateKey)
                    TelemetryManager.shared.trackNotificationPermissionResult(
                        result: result,
                        surface: .start
                    )
                }
                guard granted else { return }
                BroadcastSubscription.sync()
                let content = UNMutableNotificationContent()
                content.title = "Tracking Ride"
                content.body = "TrackMe is currently recording your route."
                content.sound = nil
                let request = UNNotificationRequest(identifier: "TrackingStarted", content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request)
            }
        }
    }

    private func startDurationTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if self.state != .idle {
                self.elapsedDurationInMillis += 1000
            }
            if self.state == .tracking || self.state == .gpsLost {
                let previousAutoPaused = self.isAutoPaused
                if self.trackingAlgorithmVersion == 2 {
                    self.isAutoPaused = AutoPausePreference.isEnabled()
                        && self.v2Session.snapshot.movementState == .stationary
                } else if self.state == .tracking {
                    let start = Date().addingTimeInterval(-GPSProcessor.autoPauseWindow)
                    self.isAutoPaused = AutoPausePreference.isEnabled() && GPSProcessor.calculateAutoPause(recentPoints: self.points.filter { $0.timestamp >= start })
                } else { self.isAutoPaused = false }
                if self.trackingAlgorithmVersion != 2 && !self.isAutoPaused { self.durationInMillis += 1000 }
                if let lastTs = self.lastGpsTimestamp {
                    let now = Date()
                    self.timeSinceLastGps = now.timeIntervalSince(lastTs)
                    let previous = self.state
                    let hasMotionSample = self.motionSensor.currentEnergy != nil
                    let isMotionStationary = self.motionSensor.isDeviceStationary()
                    let isHardwareMoving = hasMotionSample && !isMotionStationary

                    // TASK-373 (Invariant 4): Immediately restore high-accuracy GPS polling when
                    // hardware IMU detects physical movement resuming.
                    if HandsFreeReliabilityPolicy.shouldUnthrottleOnMotionWake(
                        isGpsThrottled: self.isGpsThrottled,
                        isMotionStationary: isMotionStationary,
                        hasMotionSample: hasMotionSample
                    ) {
                        self.setStationaryThrottled(false)
                        self.locationManager.startUpdatingLocation()
                    }

                    let isStationary = self.isAutoPaused || isMotionStationary
                    self.updateStillness(isStill: isStationary, fixTime: now, allowThrottle: !isHardwareMoving)

                    // TASK-372 (Invariants 2 & 5): Evaluate DwellDetector on the 1Hz timer while
                    // stationary/throttled so 5/10/15/30-min Auto-End fires deterministically even
                    // with zero CoreLocation callbacks after 3-minute stationary throttling.
                    self.syncDwellDetectorPreferences()
                    if self.isLiveShareBlockingDwell {
                        if self.dwellDetector.state != .activeTracking {
                            self.dwellDetector.reset()
                        }
                    } else if HandsFreeReliabilityPolicy.shouldEvaluateDwellOnTimerTick(
                        isAutoTripChainingEnabled: self.dwellDetector.isAutoTripChainingEnabled,
                        isLiveShareBlockingDwell: false,
                        isAutoPaused: self.isAutoPaused,
                        isMotionStationary: isMotionStationary,
                        isGpsThrottled: self.isGpsThrottled,
                        dwellState: self.dwellDetector.state
                    ), let anchorLoc = self.lastV2RawLocation ?? self.points.last {
                        let wasThrottled = self.isGpsThrottled
                        let dwellResult = self.dwellDetector.evaluate(
                            coordinate: anchorLoc.coordinate,
                            speedKmh: 0.0,
                            now: now,
                            horizontalAccuracy: anchorLoc.horizontalAccuracy
                        )
                        if dwellResult.shouldAutoEndRide {
                            self.handleAutoEndRide(
                                result: dwellResult,
                                lastLocation: anchorLoc,
                                wasGpsThrottled: wasThrottled
                            )
                            return
                        }
                    }

                    // TASK-373 (Invariant 3): Suppress false .gpsLost and location_updates_paused
                    // telemetry when stationary GPS throttling intentionally holds back callbacks.
                    if HandsFreeReliabilityPolicy.shouldSuppressGpsLost(
                        isGpsThrottled: self.isGpsThrottled,
                        isStationary: isStationary
                    ) {
                        self.state = .tracking
                    } else {
                        let timeout = isStationary ? Self.stationaryGpsLossTimeout : Self.gpsLossTimeout
                        if self.timeSinceLastGps > timeout {
                            self.state = .gpsLost
                            if previous == .tracking {
                                if HandsFreeReliabilityPolicy.shouldReportGpsPause(now: now, previous: self.lastGpsPauseTelemetryDate) {
                                    self.lastGpsPauseTelemetryDate = now
                                    TelemetryManager.shared.trackLocationUpdatesPaused()
                                }
                            }
                        } else {
                            self.state = .tracking
                        }
                    }
                    // Push immediately on a GPS-lost/restored transition, otherwise throttle.
                    self.updateLiveActivity(force: self.state != previous || previousAutoPaused != self.isAutoPaused)
                    if previousAutoPaused != self.isAutoPaused,
                       self.state == .tracking,
                       LiveSharingManager.shared.isActive {
                        LiveSharingManager.shared.syncPauseState(
                            isPaused: self.isAutoPaused,
                            pauseReason: self.isAutoPaused ? "auto" : nil
                        )
                    }
                }
            }
        }
    }

    /// Restores an in-progress ride interrupted by an app kill/crash, when it is
    /// still fresh (< 5 min) and Always-authorization is intact. Otherwise clears
    /// the marker and lets `RideRecoveryManager`'s sweep finalize the ride.
    /// This is the iOS-idiomatic substitute for Android's START_STICKY restart.
    func restoreInterruptedSessionIfNeeded(container: ModelContainer) async {
        guard state == .idle, currentRideId == nil else { return }
        guard let idString = UserDefaults.standard.string(forKey: Self.activeRideKey),
              let rideId = UUID(uuidString: idString) else { return }

        let context = ModelContext(container)
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == rideId })
        guard let ride = try? context.fetch(descriptor).first,
              ride.endTime == nil,
              let stored = ride.points, !stored.isEmpty else {
            UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
            return
        }

        let sorted = stored.sorted { $0.timestamp < $1.timestamp }
        guard let last = sorted.last,
              Date().timeIntervalSince(last.timestamp) < 300,
              locationManager.authorizationStatus == .authorizedAlways || locationManager.authorizationStatus == .authorizedWhenInUse else {
            // Stale, or permission downgraded while the app was dead — do not
            // silently resume; the orphan sweep will finalize it.
            UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
            return
        }

        // Rebuild live state and continue the SAME ride so new points append to it.
        currentRideId = rideId
        hasEmittedRideFixOutcome = !sorted.isEmpty
        rideStartTapUptime = ProcessInfo.processInfo.systemUptime
        isCurrentRideFirstRide = !DataRepository.shared.hasCompletedRealRide()
        liveShareIntervalTracker.bindExistingOrRestoreRide(rideId: rideId)
        if !LiveSharingManager.shared.isActive {
            liveShareIntervalTracker.markLiveShareEnded(at: last.timestamp)
        }
        points = sorted.map {
            let coordinate = $0.coordinate
            return CLLocation(
                coordinate: coordinate,
                altitude: $0.altitude,
                horizontalAccuracy: $0.accuracy,
                verticalAccuracy: $0.accuracy,
                course: -1,
                speed: $0.speed,
                timestamp: $0.timestamp
            )
        }
        trackingAlgorithmVersion = ride.trackingAlgorithmVersion ?? 1
        let restoredAggregate = trackingAlgorithmVersion == 2 && ride.hasCompleteAggregate
            ? ride.aggregateSnapshot : RideMetrics.reconstructed(from: sorted)
        totalDistance = restoredAggregate.distanceMeters
        durationInMillis = Double(restoredAggregate.movingDurationMillis)
        elapsedDurationInMillis = max(0, Date().timeIntervalSince(ride.startTime)) * 1000
        selectedPersona = ride.ridePersona
        v2Session.reset(persona: selectedPersona, distance: restoredAggregate.distanceMeters,
            duration: restoredAggregate.movingDurationMillis, peak: restoredAggregate.maxSpeedMps)
        v2LocationEligibleAfter = ride.startTime
        lastAcceptedV2LocationTimestamp = last.timestamp
        lastV2RawLocation = CLLocation(
            coordinate: last.rawCoordinate,
            altitude: last.altitude,
            horizontalAccuracy: last.accuracy,
            verticalAccuracy: last.accuracy,
            course: -1,
            speed: last.speed,
            timestamp: last.timestamp
        )
        lastV2DisplayCoordinate = last.coordinate
        locationManager.activityType = Self.activityType(for: selectedPersona)
        rideStartTime = ride.startTime
        gpsAccuracyMeters = (last.accuracy.isFinite && last.accuracy >= 0) ? last.accuracy : nil
        lastGpsTimestamp = last.timestamp
        timeSinceLastGps = Date().timeIntervalSince(last.timestamp)
        currentSpeed = 0.0
        maxSpeedMps = restoredAggregate.maxSpeedMps
        // A manual-pause boundary is persisted even if the app dies before the next fix. Keep the
        // live accumulator aligned with RideMetrics.reconstructed when that ride is restored.
        skipsNextDistanceSegmentAfterManualPause = last.isPaused
        state = .tracking

        startLocationUpdatesAndTimer()
        RideActivityManager.shared.startActivity(
            rideId: rideId.uuidString,
            startedAt: Date().addingTimeInterval(-durationInMillis / 1000)
        )
        ToastManager.shared.show(message: LocalizationHelper.localized("Resumed your interrupted ride"), style: .info)
    }

    func stopTracking(
        discard: Bool = false,
        endedAtOverride: Date? = nil,
        stopKindOverride: LiveShareStopKind? = nil
    ) {
        standbyTimeoutTimer?.invalidate()
        standbyTimeoutTimer = nil
        standbyStartedAt = nil
        standbyExpiresAt = nil
        HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
        isStandbyActive = false
        isCurrentRideAutoStarted = false
        dwellDetector.reset()
        v2Pedometer.stop()
        locationManager.stopUpdatingLocation()
        motionSensor.stopListening()

        // §6.1.1 #4. The question is about a ride that is running; leaving it on the lock screen
        // after the ride ended makes the app look like it is still recording, which is the opposite
        // of what this notification exists to prevent.
        ForgottenRideNotifier.cancel()
        setStationaryThrottled(false)
        stillnessStartedAt = nil
        forgottenRideAsked = false
        state = .idle
        timer?.invalidate()
        timer = nil
        storageWarningShown = false
        UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["StorageLow"])

        RideActivityManager.shared.end(
            startedAt: Date().addingTimeInterval(-durationInMillis / 1000),
            distanceMeters: totalDistance,
            speedMps: 0,
            pausedElapsed: durationInMillis / 1000
        )

        let endedAt = endedAtOverride ?? Date()
        if let id = currentRideId {
            if discard {
                emitRideNoFixIfNeeded()
                liveShareIntervalTracker.clear()
                DataRepository.shared.deleteRide(rideId: id)
            } else {
                emitRideNoFixIfNeeded()
                if LiveSharingManager.shared.isActive {
                    liveShareIntervalTracker.markLiveShareEnded(at: endedAt)
                }
                finalizeSegment(id: id, endedAt: endedAt)
            }
        }
        let finalDistanceMeters = totalDistance
        currentRideId = nil
        GroupRideManager.shared.rideEnded()
        rideStartTime = nil
        gpsAccuracyMeters = nil
        elapsedDurationInMillis = 0
        if discard {
            points.removeAll(keepingCapacity: false)
            totalDistance = 0
            currentSpeed = 0
            durationInMillis = 0
            maxSpeedMps = 0
        }
        skipsNextDistanceSegmentAfterManualPause = false
        v2LocationEligibleAfter = .distantPast
        lastAcceptedV2LocationTimestamp = nil
        lastV2RawLocation = nil
        lastV2DisplayCoordinate = nil
        selectedPersona = .auto
        locationManager.activityType = LocationSessionConfig.recordingRide.activityType
        let keepBackgroundForGroup = GroupRideManager.shared.state.isActive
        locationManager.allowsBackgroundLocationUpdates = keepBackgroundForGroup
        locationManager.showsBackgroundLocationIndicator = keepBackgroundForGroup
        GroupRideManager.shared.refreshLocationSource()

        // Stop live sharing when the ride ends
        if LiveSharingManager.shared.isActive && LiveSharingManager.shared.isRideLinked {
            let resolvedStopKind = stopKindOverride ?? .riderConfirmed
            LiveSharingManager.shared.stopSession(
                reason: resolvedStopKind == .autoDwellEnded ? "Ride auto-ended." : "Ride ended successfully.",
                stopKind: resolvedStopKind,
                notifyWatchersOnEndOverride: discard ? false : nil,
                distanceKm: (!discard && finalDistanceMeters > 0) ? finalDistanceMeters / 1000.0 : nil
            )
        }

        // §6.1.4 #22. Evaluated after the ride state is settled, so "is a ride active" is a fact
        // rather than something read mid-teardown. A rider who finishes first and stays in the
        // group for the back marker is doing something entirely ordinary — this tells them they are
        // still visible; it never leaves the group for them.
        let groupNow = GroupRideManager.shared.state
        Task { await GroupPresenceNotifier.notifyIfStillLive(
            groupId: groupNow.groupId,
            groupName: groupNow.groupName,
            isGroupLive: groupNow.isActive,
            isRideActive: false
        ) }
    }

    /// TASK-372: Finishes a ride from the ForgottenRideNotifier action, cropping trailing
    /// stationary points since `stillnessStartedAt` when Hands-Free Auto-Stop is OFF.
    @MainActor
    func finishForgottenRideFromNotification() {
        guard state != .idle, let id = currentRideId else {
            stopTracking()
            return
        }
        syncDwellDetectorPreferences()
        if !dwellDetector.isAutoTripChainingEnabled, let cutoff = stillnessStartedAt {
            let prePrunePointCount = points.count
            if points.contains(where: { $0.timestamp <= cutoff }) {
                points.removeAll { $0.timestamp > cutoff }
                applyCroppedMetricsAfterDwellPrune(prePrunePointCount: prePrunePointCount)
                DataRepository.shared.deletePointsAfter(rideId: id, timestamp: cutoff)
                stopTracking(endedAtOverride: cutoff)
                return
            }
        }
        stopTracking()
    }

    /// SCOPE_1.8.7 §6.1.1 scenario 4 — track how long the rider has been still, and ask once.
    ///
    /// - Parameter fixTime: the location's own timestamp, not the wall clock. A batch of fixes
    ///   delivered late — which is exactly what happens when a suspended app is resumed — would
    ///   otherwise look like 45 minutes of stillness compressed into a second, and the rider would
    ///   be asked about a ride they are actively on.
    private func updateStillness(isStill: Bool, fixTime: Date, allowThrottle: Bool = true) {
        guard isStill else {
            // Moving again. Reset the clock but keep `forgottenRideAsked`: the policy is once per
            // ride, and a rider who moves, stops again and gets asked a second time is being argued
            // with by an app that already had its answer.
            stillnessStartedAt = nil
            ForgottenRideNotifier.cancel()
            // TASK-351 (BATT-01): Restore high-accuracy polling instantly on motion
            if isGpsThrottled {
                setStationaryThrottled(false)
            }
            return
        }

        let startedAt = stillnessStartedAt ?? fixTime
        if stillnessStartedAt == nil { stillnessStartedAt = fixTime }

        let stillnessSeconds = fixTime.timeIntervalSince(startedAt)
        guard stillnessSeconds >= 0 else { return }

        // TASK-351 (BATT-01): Throttle GPS polling rate when confirmed stationary > 3m
        if allowThrottle,
           AdaptiveGpsThrottlePolicy.shouldThrottle(isStationary: true, stillnessDuration: stillnessSeconds) {
            if !isGpsThrottled {
                setStationaryThrottled(true)
            }
        }

        syncDwellDetectorPreferences()
        guard ForgottenRideNotice.shouldAsk(
            stillnessSeconds: stillnessSeconds,
            alreadyAsked: forgottenRideAsked,
            isTracking: (state == .tracking || state == .gpsLost) && currentRideId != nil,
            autoTripChainingEnabled: dwellDetector.isAutoTripChainingEnabled
        ) else { return }

        forgottenRideAsked = true
        let elapsedSeconds = elapsedDurationInMillis / 1000
        Task { await ForgottenRideNotifier.notifyForgottenRide(
            elapsedSeconds: elapsedSeconds,
            stillSince: startedAt
        ) }
    }

    /**
     * TASK-351 (BATT-01): Updates CLLocationManager accuracy and distance filter.
     * When stationary for > 3 minutes, stepping down accuracy and increasing distance filter
     * slashes background location wakeups while preserving GPS lock.
     */
    func setStationaryThrottled(_ throttled: Bool) {
        guard isGpsThrottled != throttled else { return }
        isGpsThrottled = throttled
        if throttled {
            locationManager.desiredAccuracy = AdaptiveGpsThrottlePolicy.throttledAccuracy
            locationManager.distanceFilter = AdaptiveGpsThrottlePolicy.throttledDistanceFilter
        } else {
            let config = LocationSessionConfig.recordingRide
            locationManager.desiredAccuracy = config.desiredAccuracy
            locationManager.distanceFilter = config.distanceFilter
        }
    }

    /// Cancels a just-started ride without finalization, cloud sync, or post-ride surfaces.
    /// The policy is checked again here so a stale UI affordance cannot discard a real ride.
    @discardableResult
    func discardNearEmptyRideStart() -> Bool {
        guard state != .idle,
              let id = currentRideId,
              RideStartAbortPolicy.canOfferPostCommitUndo(
                durationInMillis: elapsedDurationInMillis,
                distanceMeters: totalDistance
              ) else { return false }

        locationManager.stopUpdatingLocation()
        dwellDetector.reset()
        v2Pedometer.stop()
        motionSensor.stopListening()
        ForgottenRideNotifier.cancel()
        setStationaryThrottled(false)
        stillnessStartedAt = nil
        forgottenRideAsked = false
        timer?.invalidate()
        timer = nil
        storageWarningShown = false
        isCurrentRideAutoStarted = false
        state = .idle
        UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["StorageLow"])

        RideActivityManager.shared.end(
            startedAt: Date().addingTimeInterval(-durationInMillis / 1000),
            distanceMeters: totalDistance,
            speedMps: 0,
            pausedElapsed: durationInMillis / 1000
        )

        // Deliberately skips finishRide/ride_completed/reveal generation for an explicit start abort.
        emitRideNoFixIfNeeded()
        liveShareIntervalTracker.clear()
        DataRepository.shared.deleteRide(rideId: id)
        currentRideId = nil
        GroupRideManager.shared.rideEnded()
        GroupRideManager.shared.refreshLocationSource()
        points.removeAll(keepingCapacity: false)
        currentSpeed = 0
        totalDistance = 0
        maxSpeedMps = 0
        durationInMillis = 0
        elapsedDurationInMillis = 0
        v2LocationEligibleAfter = .distantPast
        lastAcceptedV2LocationTimestamp = nil
        lastV2RawLocation = nil
        lastV2DisplayCoordinate = nil
        selectedPersona = .auto
        locationManager.activityType = LocationSessionConfig.recordingRide.activityType
        isAutoPaused = false
        gpsAccuracyMeters = nil
        rideStartTime = nil
        timeSinceLastGps = 0
        lastGpsTimestamp = nil

        if LiveSharingManager.shared.isActive && LiveSharingManager.shared.isRideLinked {
            LiveSharingManager.shared.stopSession(reason: "Ride start cancelled.")
        }
        return true
    }

    /// TASK-371: Discards a short indoor test ride, enables Hands-Free trip chaining, and
    /// transitions directly into the 2-hour low-power standby loop.
    @MainActor
    func discardNearEmptyRideAndArmStandby() {
        HandsFreePreferencesMigration.setHandsFreeEnabled(true)
        syncDwellDetectorPreferences()

        let anchorCoord = lastV2RawLocation?.coordinate
            ?? points.last?.coordinate
            ?? locationManager.location?.coordinate

        v2Pedometer.stop()
        motionSensor.stopListening()
        ForgottenRideNotifier.cancel()
        setStationaryThrottled(false)
        stillnessStartedAt = nil
        forgottenRideAsked = false
        timer?.invalidate()
        timer = nil
        storageWarningShown = false
        isCurrentRideAutoStarted = false
        state = .idle
        UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["StorageLow"])

        RideActivityManager.shared.end(
            startedAt: Date().addingTimeInterval(-durationInMillis / 1000),
            distanceMeters: totalDistance,
            speedMps: 0,
            pausedElapsed: durationInMillis / 1000
        )

        if let id = currentRideId {
            emitRideNoFixIfNeeded()
            liveShareIntervalTracker.clear()
            DataRepository.shared.deleteRide(rideId: id)
        }
        currentRideId = nil
        GroupRideManager.shared.rideEnded()
        points.removeAll(keepingCapacity: false)
        currentSpeed = 0
        totalDistance = 0
        maxSpeedMps = 0
        durationInMillis = 0
        elapsedDurationInMillis = 0
        skipsNextDistanceSegmentAfterManualPause = false
        v2LocationEligibleAfter = .distantPast
        lastAcceptedV2LocationTimestamp = nil
        lastV2RawLocation = nil
        lastV2DisplayCoordinate = nil
        selectedPersona = .auto
        locationManager.activityType = LocationSessionConfig.recordingRide.activityType
        isAutoPaused = false
        gpsAccuracyMeters = nil
        rideStartTime = nil
        timeSinceLastGps = 0
        lastGpsTimestamp = nil
        GroupRideManager.shared.refreshLocationSource()

        if LiveSharingManager.shared.isActive && LiveSharingManager.shared.isRideLinked {
            LiveSharingManager.shared.stopSession(reason: "Ride test discarded; armed hands-free standby.")
        }

        if dwellDetector.isAutoTripChainingEnabled && !isLiveShareBlockingDwell {
            enterStandby(anchorCoordinate: anchorCoord, trigger: "indoor_test_discard")
        } else {
            locationManager.stopUpdatingLocation()
            let keepBackgroundForGroup = GroupRideManager.shared.state.isActive
            locationManager.allowsBackgroundLocationUpdates = keepBackgroundForGroup
            locationManager.showsBackgroundLocationIndicator = keepBackgroundForGroup
        }
    }

    func pauseTracking() {
        if state == .tracking || state == .gpsLost || state == .storageLow {
            // TASK-257, shvm: record *that* the pause happened, at the place it happened.
            //
            // A manual pause used to leave nothing behind. Recording stopped, so the fix before and
            // the fix after ended up adjacent in storage with the pause flag clear on both, and
            // every consumer read the jump between them as travel -- distance counted, and a
            // straight line drawn through buildings the rider never rode past.
            //
            // Auto-pause never had this problem because it flags its points. This gives a manual
            // pause the same evidence, and it is a real position rather than a synthetic one: where
            // the rider was when they pressed pause. One marker is enough -- carrying `isPaused`,
            // it excludes *both* segments touching it, the one into the pause and the one out.
            skipsNextDistanceSegmentAfterManualPause = true
            markPauseBoundary()
            state = .paused
            dwellDetector.reset()
            v2Session.pause()
            v2Pedometer.stop()
            currentSpeed = 0.0
            updateLiveActivity(force: true)
            if LiveSharingManager.shared.isActive {
                let pausedRefLoc = trackingAlgorithmVersion == 2
                    ? (lastV2DisplayCoordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) } ?? lastV2RawLocation ?? points.last)
                    : points.last
                LiveSharingManager.shared.updateTrackingLocation(
                    pausedRefLoc,
                    isPaused: true,
                    pauseReason: "manual"
                )
            }
        }
    }

    /// Writes the current position as a paused point, so the pause is visible in the point stream.
    ///
    /// Best-effort: with no last fix there is nothing truthful to write, and inventing a position
    /// would be worse than leaving the gap — the gap is at least honest, and the renderer's
    /// time-and-speed rule still dots it.
    private func markPauseBoundary() {
        guard let rideId = currentRideId, let last = points.last else { return }
        let raw = trackingAlgorithmVersion == 2 ? (lastV2RawLocation ?? last) : last
        let display = trackingAlgorithmVersion == 2 ? (lastV2DisplayCoordinate ?? last.coordinate) : nil
        DataRepository.shared.savePointBackground(
            rideId: rideId,
            lat: raw.coordinate.latitude,
            lng: raw.coordinate.longitude,
            alt: raw.altitude,
            acc: raw.horizontalAccuracy,
            spd: 0,
            ts: Date(),
            paused: true,
            pauseOrigin: PauseOriginWire.manual,
            displayLat: display?.latitude,
            displayLng: display?.longitude,
            checkpoint: trackingAlgorithmVersion == 2 ? RideAggregateSnapshot.live(
                distanceMeters: totalDistance, movingDurationMillis: durationInMillis,
                maxSpeedMps: maxSpeedMps, pointCount: points.count) : nil
        )
    }

    func resumeTracking() {
        guard state == .paused || state == .storageLow else { return }

        if state == .storageLow {
            // Re-check before restarting; stay parked if still low.
            if StorageHealthMonitor.isLowStorage() {
                ToastManager.shared.show(
                    message: LocalizationHelper.localized("Storage almost full. Tracking is paused. Free device storage, then resume in TrackMe."),
                    style: .error
                )
                return
            }
            storageWarningShown = false
            // enterStorageLowState() stopped updates — restart them.
            locationManager.startUpdatingLocation()
        }

        v2Session.resume()
        v2Pedometer.start(persona: selectedPersona)
        state = .tracking
        if MotionSensorManager.isMotionFusionEnabled {
            motionSensor.startListening()
        }
        if trackingAlgorithmVersion == 2 {
            // A delayed batch can contain fixes captured during the explicit manual pause. They
            // belong to the ride's wall-clock span but not its recorded movement.
            v2LocationEligibleAfter = Date()
            timeSinceLastGps = lastGpsTimestamp.map { max(0, Date().timeIntervalSince($0)) } ?? 0
        } else {
            lastGpsTimestamp = Date()
            timeSinceLastGps = 0
        }
        updateLiveActivity(force: true)
        if LiveSharingManager.shared.isActive {
            let resumeLoc = trackingAlgorithmVersion == 2
                ? (lastV2DisplayCoordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) } ?? lastV2RawLocation ?? points.last)
                : points.last
            LiveSharingManager.shared.updateTrackingLocation(
                resumeLoc,
                isPaused: isAutoPaused,
                pauseReason: isAutoPaused ? "auto" : nil
            )
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // TASK-372/373: Enforce persisted 2-hour standby deadline on every Core Location wake,
        // including after background timer suspension or OS background relaunch.
        let wakeNow = max(Date(), locations.last?.timestamp ?? Date())
        if enforceStandbyExpiryIfNeeded(now: wakeNow) {
            return
        }

        // TASK-369: Standby Trip Chaining evaluation
        if dwellDetector.state == .standbyWaitingForNextTrip || isStandbyActive {
            syncDwellDetectorPreferences()
            guard dwellDetector.isAutoTripChainingEnabled, !isLiveShareBlockingDwell else {
                stopStandby()
                return
            }
            guard let newest = locations.last else { return }
            let speedKmh = max(0, newest.speed) * 3.6
            let result = dwellDetector.evaluate(
                coordinate: newest.coordinate,
                speedKmh: speedKmh,
                now: newest.timestamp,
                horizontalAccuracy: newest.horizontalAccuracy
            )
            if result.shouldStopStandby {
                stopStandby()
            } else if result.shouldAutoStartNextRide {
                startNewAutoChainedRide(at: newest)
            }
            return
        }

        guard state == .tracking || state == .gpsLost, let rideId = currentRideId else { return }

        let accumulationState = state

        // Storage guard (throttled — the resource-values call is a syscall).
        if Date().timeIntervalSince(lastStorageCheck) >= 5 {
            lastStorageCheck = Date()
            if StorageHealthMonitor.isLowStorage() {
                enterStorageLowState()
                return
            }
        }

        if trackingAlgorithmVersion == 2 {
            let stateBeforeDelivery = state
            let now = Date()
            var newestAdmitted: CLLocation?
            var newestRecorded: CLLocation?
            let orderedLocations = locations.enumerated().sorted { lhs, rhs in
                if lhs.element.timestamp == rhs.element.timestamp { return lhs.offset < rhs.offset }
                return lhs.element.timestamp < rhs.element.timestamp
            }.map { $0.element }

            for location in orderedLocations {
                let result = processV2Location(location, rideId: rideId, now: now)
                if result.admitted { newestAdmitted = location }
                if result.recorded { newestRecorded = location }
            }

            // TASK-369: Evaluate dwell detection for active Tracking V2
            if let newest = newestRecorded ?? newestAdmitted {
                syncDwellDetectorPreferences()
                if dwellDetector.isAutoTripChainingEnabled && !isLiveShareBlockingDwell {
                    let speedKmh = max(0, currentSpeed) * 3.6
                    let dwellResult = dwellDetector.evaluate(
                        coordinate: newest.coordinate,
                        speedKmh: speedKmh,
                        now: newest.timestamp,
                        horizontalAccuracy: newest.horizontalAccuracy
                    )
                    if dwellResult.shouldAutoEndRide {
                        handleAutoEndRide(result: dwellResult, lastLocation: newest, wasGpsThrottled: isGpsThrottled)
                        return
                    }
                } else {
                    dwellDetector.reset()
                }
            }

            if let newestAdmitted {
                lastGpsTimestamp = newestAdmitted.timestamp
                let acc = newestAdmitted.horizontalAccuracy
                gpsAccuracyMeters = (acc.isFinite && acc >= 0) ? acc : nil
                let isStationary = isAutoPaused || motionSensor.isDeviceStationary()
                if HandsFreeReliabilityPolicy.shouldSuppressGpsLost(
                    isGpsThrottled: isGpsThrottled,
                    isStationary: isStationary
                ) {
                    state = .tracking
                } else {
                    let timeout = isStationary ? Self.stationaryGpsLossTimeout : Self.gpsLossTimeout
                    state = timeSinceLastGps > timeout ? .gpsLost : .tracking
                }
                if stateBeforeDelivery == .gpsLost && state == .tracking {
                    let now = Date()
                    if now.timeIntervalSince(lastGpsResumeTelemetryDate) >= Self.gpsPauseTelemetryDebounce {
                        lastGpsResumeTelemetryDate = now
                        TelemetryManager.shared.trackLocationUpdatesResumed()
                    }
                }
            }

            // Presence and live-share need only the newest route-admitted fix from a delivered
            // batch. Sending every historical fix can make a remote marker walk backward.
            if LiveSharingManager.shared.isActive {
                LiveSharingManager.shared.updateTrackingLocation(
                    newestRecorded ?? newestAdmitted,
                    isPaused: isAutoPaused,
                    pauseReason: isAutoPaused ? "auto" : nil
                )
            }
            if let newestRecorded, GroupRideManager.shared.state.isActive {
                GroupRideManager.shared.updateLatestLocation(
                    newestRecorded,
                    moving: currentSpeed > 0.5,
                    riding: currentRideId != nil
                )
            }

            updateLiveActivity(force: state != stateBeforeDelivery)
            return
        }

        let recoveredFromGpsLost = state == .gpsLost
        lastGpsTimestamp = Date()
        timeSinceLastGps = 0
        if recoveredFromGpsLost {
            state = .tracking
            let now = Date()
            if now.timeIntervalSince(lastGpsResumeTelemetryDate) >= Self.gpsPauseTelemetryDebounce {
                lastGpsResumeTelemetryDate = now
                TelemetryManager.shared.trackLocationUpdatesResumed()
            }
        }

        for location in locations {
            // 1. Outlier removal
            if let previous = points.last {
                if GPSProcessor.isOutlier(current: location, previous: previous) {
                    continue
                }
            }

            // 2. Smoothing
            let smoothedLocation = GPSProcessor.smooth(points: points, newPoint: location)

            // 3. Distance Calculation & Auto-Pause Gate
            let rawSpeed = max(smoothedLocation.speed, 0)
            let dist = points.last.map { smoothedLocation.distance(from: $0) } ?? 0

            let isHardwareStill = MotionSensorManager.isMotionFusionEnabled && motionSensor.isDeviceStationary()
            let isStationaryDrift = MotionSensorManager.isMotionFusionEnabled && !points.isEmpty && rawSpeed < MotionSensorManager.driftSpeedThreshold && dist < MotionSensorManager.driftDistanceThreshold
            let effectiveSpeed = (isHardwareStill || isStationaryDrift) ? 0 : rawSpeed

            let isPaused: Bool
            if isHardwareStill || isStationaryDrift {
                isPaused = true
            } else if AutoPausePreference.isEnabled() {
                let fifteenSecAgo = smoothedLocation.timestamp.addingTimeInterval(-15)
                let recentWindow = points.filter { $0.timestamp >= fifteenSecAgo }
                isPaused = GPSProcessor.calculateAutoPause(recentPoints: recentWindow)
            } else { isPaused = false }

            // §6.1.1 #4. Deliberately the raw stillness signal rather than `isPaused`: auto-pause
            // can be switched off, and a rider who switched it off is if anything more likely to
            // end up with a ride running in a pocket, because nothing else is watching for
            // stillness on their behalf.
            updateStillness(
                isStill: isHardwareStill || isStationaryDrift,
                fixTime: smoothedLocation.timestamp
            )

            currentSpeed = effectiveSpeed
            maxSpeedMps = max(maxSpeedMps, effectiveSpeed)
            // The persisted pause marker excludes the segment to this first accepted fix. Mirror
            // that rule in the live aggregate so the HUD and finalized ride never count movement
            // that happened while recording was manually paused.
            let crossesManualPause = skipsNextDistanceSegmentAfterManualPause
            skipsNextDistanceSegmentAfterManualPause = false
            if MotionSensorManager.distanceShouldAccumulate(
                state: accumulationState,
                isPaused: isPaused,
                crossesManualPause: crossesManualPause,
                dist: dist,
                effectiveSpeed: effectiveSpeed
            ) {
                totalDistance += dist
            }

            points.append(smoothedLocation)
            let v1Acc = smoothedLocation.horizontalAccuracy
            gpsAccuracyMeters = (v1Acc.isFinite && v1Acc >= 0) ? v1Acc : nil
            emitRideFirstFixIfNeeded(accuracyMeters: smoothedLocation.horizontalAccuracy)


            // 5. Offline-First Database Write
            DataRepository.shared.savePointBackground(
                rideId: rideId,
                lat: smoothedLocation.coordinate.latitude,
                lng: smoothedLocation.coordinate.longitude,
                alt: smoothedLocation.altitude,
                acc: smoothedLocation.horizontalAccuracy,
                spd: effectiveSpeed,
                ts: smoothedLocation.timestamp,
                paused: isPaused,
                pauseOrigin: isPaused ? PauseOriginWire.auto : nil
            )

            // 6. Push to Live Sharing Manager
            if LiveSharingManager.shared.isActive {
                LiveSharingManager.shared.updateTrackingLocation(
                    smoothedLocation,
                    isPaused: isPaused,
                    pauseReason: isPaused ? "auto" : nil
                )
            }

            if GroupRideManager.shared.state.isActive {
                GroupRideManager.shared.updateLatestLocation(
                    smoothedLocation,
                    moving: effectiveSpeed > 0.5,
                    riding: currentRideId != nil
                )
            }

        }

        // TASK-369: Evaluate dwell detection for active Tracking V1
        if let lastLoc = points.last {
            syncDwellDetectorPreferences()
            if dwellDetector.isAutoTripChainingEnabled && !isLiveShareBlockingDwell {
                let speedKmh = max(0, currentSpeed) * 3.6
                let dwellResult = dwellDetector.evaluate(
                    coordinate: lastLoc.coordinate,
                    speedKmh: speedKmh,
                    now: lastLoc.timestamp,
                    horizontalAccuracy: lastLoc.horizontalAccuracy
                )
                if dwellResult.shouldAutoEndRide {
                    handleAutoEndRide(result: dwellResult, lastLocation: lastLoc, wasGpsThrottled: isGpsThrottled)
                    return
                }
            } else {
                dwellDetector.reset()
            }
        }

        // Live Activity (throttled; forced when we just regained GPS).
        updateLiveActivity(force: recoveredFromGpsLost)
    }

    // MARK: - Finalization Helpers

    private func processV2Location(
        _ location: CLLocation,
        rideId: UUID,
        now: Date
    ) -> (admitted: Bool, recorded: Bool) {
        guard TrackingV2LocationAdmissionPolicy.accepts(
            timestamp: location.timestamp,
            coordinate: location.coordinate,
            horizontalAccuracy: location.horizontalAccuracy,
            eligibleAfter: v2LocationEligibleAfter,
            lastAcceptedAt: lastAcceptedV2LocationTimestamp,
            now: now
        ) else { return (false, false) }
        lastAcceptedV2LocationTimestamp = location.timestamp
        v2Pedometer.start(persona: selectedPersona)
        let before = v2Session.snapshot
        let snapshot = v2Session.add(TrackingV2Sample(
            latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
            horizontalAccuracyMeters: Float(location.horizontalAccuracy),
            elapsedRealtimeMillis: Int64((ProcessInfo.processInfo.systemUptime
                + location.timestamp.timeIntervalSince(now)) * 1_000),
            gpsSpeedMetersPerSecond: location.speed >= 0 ? Float(location.speed) : nil,
            gpsSpeedAccuracyMetersPerSecond: location.speedAccuracy >= 0 ? Float(location.speedAccuracy) : nil,
            motionEnergyMetersPerSecondSquared: motionSensor.currentEnergy,
            motionSampleAgeMillis: motionSensor.sampleAgeMillis,
            cumulativeStepCount: v2Pedometer.steps, stepAgeMillis: v2Pedometer.ageMillis,
            stepCadenceHz: v2Pedometer.cadence,
            persona: selectedPersona,
            powerMode: ProcessInfo.processInfo.isLowPowerModeEnabled ? .batterySaver : .normal
        ), autoPauseEnabled: AutoPausePreference.isEnabled())
        guard snapshot.rejectedOutlierCount == before.rejectedOutlierCount else {
            // A current but implausible coordinate proves delivery, not route position.
            return (true, false)
        }
        currentSpeed = Double(snapshot.currentSpeedMetersPerSecond)
        totalDistance = v2Session.distanceMeters
        durationInMillis = Double(v2Session.movingDurationMillis)
        maxSpeedMps = v2Session.maxSpeedMps
        isAutoPaused = v2Session.isAutoPaused
        updateStillness(isStill: snapshot.movementState == .stationary, fixTime: location.timestamp)
        let displayPoint = snapshot.routeSegments.last?.last
        let displayCoordinate = displayPoint.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        } ?? lastV2DisplayCoordinate ?? location.coordinate
        lastV2DisplayCoordinate = displayCoordinate
        lastV2RawLocation = location
        points.append(CLLocation(
            coordinate: displayCoordinate,
            altitude: location.altitude,
            horizontalAccuracy: location.horizontalAccuracy,
            verticalAccuracy: location.verticalAccuracy,
            course: location.course,
            speed: currentSpeed,
            timestamp: location.timestamp
        ))
        emitRideFirstFixIfNeeded(accuracyMeters: location.horizontalAccuracy)
        let checkpoint = RideAggregateSnapshot.live(distanceMeters: totalDistance,
            movingDurationMillis: durationInMillis, maxSpeedMps: maxSpeedMps, pointCount: points.count)
        DataRepository.shared.savePointBackground(rideId: rideId,
            lat: location.coordinate.latitude, lng: location.coordinate.longitude,
            alt: location.altitude, acc: location.horizontalAccuracy, spd: currentSpeed,
            ts: location.timestamp, paused: isAutoPaused,
            pauseOrigin: isAutoPaused ? PauseOriginWire.auto : nil,
            displayLat: displayCoordinate.latitude,
            displayLng: displayCoordinate.longitude,
            checkpoint: checkpoint)
        return (true, true)
    }

    /// Finalize the ride identified by `id` using the authoritative in-memory
    /// segment distance/duration. Keeping finalization in one path ensures the
    /// A1 good-ride hook and telemetry fire consistently when recording stops.
    private func finalizeSegment(id: UUID, endedAt: Date) {
        let aggregate = RideAggregateSnapshot.live(
            distanceMeters: totalDistance,
            movingDurationMillis: durationInMillis,
            maxSpeedMps: maxSpeedMps,
            pointCount: points.count,
            elevationGainMeters: RideMetrics.elevationGainMeters(fromLocations: points)
        )
        let intervals = liveShareIntervalTracker.finalizeIntervals(for: id, endedAt: endedAt)
        DataRepository.shared.finishRide(
            rideId: id,
            endedAt: endedAt,
            aggregate: aggregate,
            liveShareIntervals: intervals
        )
        TelemetryManager.shared.trackRideCompleted(
            durationSeconds: Int64(durationInMillis / 1000),
            distanceKm: totalDistance / 1000.0,
            persona: selectedPersona.rawValue,
            sourceKind: RideSource.recorded
        )

        let isJunk = totalDistance < 10.0 && durationInMillis < 2 * 60 * 1000
        if !isJunk {
            let summary = GoodRideSummary(
                rideId: id.uuidString,
                finishedAtMillis: Int64(endedAt.timeIntervalSince1970 * 1000),
                durationMillis: Int64(durationInMillis),
                distanceMeters: totalDistance
            )
            Task {
                let transition = await RideStatsStore.shared.recordGoodRide(summary)
                // The return notice is a dead-man switch keyed to the last completed activity. Move
                // it immediately; waiting for a later cold launch can leave the old due date armed.
                await WeeklyRecapScheduler.refresh()
                if transition.isFirstRideOfWeek {
                    TelemetryManager.shared.trackWeeklyStreakUpdated(
                        streakWeeks: transition.streakWeeks, froze: transition.streakFroze)
                }
                if let reveal = RevealSelector.select(transition) {
                    RevealCoordinator.shared.put(reveal)
                    // SCOPE_1.8.9 §13: the coordinator is a one-shot that Home consumes; the ride row
                    // is where The Award reads it back, and this is the only moment it exists.
                    DataRepository.shared.recordEarnedReveal(
                        rideId: id,
                        kind: reveal.kind,
                        previousBest: RevealSelector.previousBest(for: reveal.kind, in: transition),
                        milestoneCount: reveal.milestoneRideCount
                    )
                }
            }
        } else {
            ToastManager.shared.show(message: LocalizationHelper.localized("Ride saved successfully"), style: .success)
        }
    }

    // MARK: - TASK-369 Auto-End & Trip Chaining

    private func applyCroppedMetricsAfterDwellPrune(prePrunePointCount: Int) {
        guard points.count >= 2 else {
            if prePrunePointCount > points.count {
                totalDistance = 0
                durationInMillis = 0
                elapsedDurationInMillis = 0
                maxSpeedMps = 0
            }
            return
        }
        let reconstructed = RideMetrics.reconstructed(from: points.map { loc in
            GPSPoint(
                latitude: loc.coordinate.latitude,
                longitude: loc.coordinate.longitude,
                altitude: loc.altitude,
                accuracy: loc.horizontalAccuracy,
                speed: loc.speed,
                timestamp: loc.timestamp
            )
        })
        totalDistance = min(totalDistance, reconstructed.distanceMeters)
        durationInMillis = min(durationInMillis, Double(reconstructed.movingDurationMillis))
        elapsedDurationInMillis = min(elapsedDurationInMillis, Double(reconstructed.movingDurationMillis))
        maxSpeedMps = min(maxSpeedMps, reconstructed.maxSpeedMps)
    }

    private func handleAutoEndRide(
        result: DwellEvaluationResult,
        lastLocation: CLLocation,
        wasGpsThrottled: Bool = false
    ) {
        guard let id = currentRideId else { return }

        let prePrunePointCount = points.count
        let autoEndTs = result.autoEndTimestamp
        var croppedPoints = 0

        // 1. Trailing point pruning and metric cropping if enabled (never wipe all points)
        if result.shouldPruneTrailingPoints, let autoEndTs {
            if points.contains(where: { $0.timestamp <= autoEndTs }) {
                points.removeAll { $0.timestamp > autoEndTs }
                croppedPoints = max(0, prePrunePointCount - points.count)
                applyCroppedMetricsAfterDwellPrune(prePrunePointCount: prePrunePointCount)
                DataRepository.shared.deletePointsAfter(rideId: id, timestamp: autoEndTs)
            }
        }

        // Emit §3.2 telemetry before teardown resets dwell/throttle state
        TelemetryManager.shared.trackHandsFreeRideAutoEnded(
            dwellMinutes: dwellDetector.autoEndDwellMinutes,
            croppedPoints: croppedPoints,
            wasGpsThrottled: wasGpsThrottled
        )

        // 2. Post local notification
        postAutoEndNotification()

        // 3. Either transition to standby for continuous trip chaining or stop tracking
        if dwellDetector.isAutoTripChainingEnabled && !isLiveShareBlockingDwell {
            stopTrackingForAutoChaining(lastLocation: lastLocation, result: result)
        } else {
            stopTracking(
                endedAtOverride: result.shouldPruneTrailingPoints ? autoEndTs : nil,
                stopKindOverride: .autoDwellEnded
            )
        }
    }

    private func postAutoEndNotification() {
        let personaLabel = LocalizationHelper.localized(selectedPersona.displayName)
        let distanceKm = totalDistance / 1000.0
        let distanceFormatted = String(format: "%.1f km", distanceKm)

        let content = UNMutableNotificationContent()
        content.title = LocalizationHelper.localized("Ride Automatically Completed")
        content.body = LocalizationHelper.formatted(
            "Your %1$@ ride of %2$@ has been saved to History.",
            personaLabel,
            distanceFormatted
        )
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "AutoTripSaved_\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    private func stopTrackingForAutoChaining(lastLocation: CLLocation, result: DwellEvaluationResult) {
        guard let id = currentRideId else { return }

        v2Pedometer.stop()
        motionSensor.stopListening()
        ForgottenRideNotifier.cancel()
        setStationaryThrottled(false)
        stillnessStartedAt = nil
        forgottenRideAsked = false
        isCurrentRideAutoStarted = false
        state = .idle
        timer?.invalidate()
        timer = nil
        storageWarningShown = false
        UserDefaults.standard.removeObject(forKey: Self.activeRideKey)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["StorageLow"])

        RideActivityManager.shared.end(
            startedAt: Date().addingTimeInterval(-durationInMillis / 1000),
            distanceMeters: totalDistance,
            speedMps: 0,
            pausedElapsed: durationInMillis / 1000
        )

        let endedAt = result.shouldPruneTrailingPoints ? (result.autoEndTimestamp ?? Date()) : Date()
        if LiveSharingManager.shared.isActive {
            liveShareIntervalTracker.markLiveShareEnded(at: endedAt)
        }
        finalizeSegment(id: id, endedAt: endedAt)

        let finalDistanceMeters = totalDistance
        currentRideId = nil
        GroupRideManager.shared.rideEnded()
        rideStartTime = nil
        gpsAccuracyMeters = nil
        elapsedDurationInMillis = 0
        points.removeAll(keepingCapacity: false)
        totalDistance = 0
        currentSpeed = 0
        durationInMillis = 0
        maxSpeedMps = 0
        skipsNextDistanceSegmentAfterManualPause = false
        v2LocationEligibleAfter = .distantPast
        lastAcceptedV2LocationTimestamp = nil
        lastV2RawLocation = nil
        lastV2DisplayCoordinate = nil
        GroupRideManager.shared.refreshLocationSource()

        if LiveSharingManager.shared.isActive && LiveSharingManager.shared.isRideLinked {
            LiveSharingManager.shared.stopSession(
                reason: "Ride auto-ended.",
                stopKind: .autoDwellEnded,
                distanceKm: finalDistanceMeters > 0 ? finalDistanceMeters / 1000.0 : nil
            )
        }

        let groupNow = GroupRideManager.shared.state
        Task { await GroupPresenceNotifier.notifyIfStillLive(
            groupId: groupNow.groupId,
            groupName: groupNow.groupName,
            isGroupLive: groupNow.isActive,
            isRideActive: false
        ) }

        // Transition dwell detector to standby waiting for next trip breakout (capped at 2h)
        let anchorCoord = result.dwellAnchorCoordinate ?? lastLocation.coordinate
        enterStandby(anchorCoordinate: anchorCoord, trigger: "auto_end_dwell")
    }

    private func startNewAutoChainedRide(at location: CLLocation) {
        let standbyWaitSeconds = standbyStartedAt.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        standbyTimeoutTimer?.invalidate()
        standbyTimeoutTimer = nil
        standbyStartedAt = nil
        standbyExpiresAt = nil
        HandsFreeReliabilityPolicy.persistStandbyExpiry(nil)
        isStandbyActive = false
        startTracking(persona: .auto)

        guard state != .idle, currentRideId != nil else { return }
        isCurrentRideAutoStarted = true
        TelemetryManager.shared.trackHandsFreeRideAutoStarted(
            standbyWaitSeconds: standbyWaitSeconds,
            activityType: RidePersona.auto.rawValue
        )

        let content = UNMutableNotificationContent()
        content.title = LocalizationHelper.localized("New Ride Automatically Started")
        content.body = LocalizationHelper.localized("TrackMe detected you're on the move and started recording.")
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "AutoTripStarted_\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

}
