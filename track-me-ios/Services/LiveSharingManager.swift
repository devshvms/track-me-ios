import Foundation
import SwiftUI
import CoreLocation
import Combine
import FirebaseAuth

enum LiveShareStopKind: String, Equatable {
    case riderConfirmed = "rider_confirmed"
    case autoDwellEnded = "auto_dwell_ended"
    case expired = "expired"
}

/// Why `startSession` didn't start, for callers that wait on it (TASK-468 Live ride). The
/// rider already sees a toast for each of these; this only lets the caller stop too.
enum LiveShareStartError: Error, Equatable {
    case alreadyActive
    case signedOut
    case authExpired
    case transport
    case invalidResponse
    case http(statusCode: Int, retryAfterSeconds: TimeInterval?)
    /// TASK-468 E1: a paired start the relay refused because its Live ride switch is off
    /// (`409 LIVE_RIDE_DISABLED`). The caller starts a plain live share instead, so no error shows.
    case liveRideDisabled
    /// The ride ended while its share was still starting, so the share was ended instead of shown.
    case rideEnded
}

@Observable
class LiveSharingManager {
    static let shared = LiveSharingManager()

    private let errorLogger: ErrorLogger

    static let maxAutoWatchers = 5

    var isActive: Bool = false
    var isStarting: Bool = false
    var isRideLinked: Bool = false
    var isLiveSharePrimary: Bool = false
    var notifyWatchersOnEnd: Bool = true {
        didSet { if oldValue != notifyWatchersOnEnd { persistActiveSession() } }
    }
    /// The Live ride's "Let friends join" (`LiveRideManager.allowsJoining`), kept with the share so
    /// a host who turned it off still hands out a watch-only link after a kill.
    var allowsJoining: Bool = true {
        didSet { if oldValue != allowsJoining { persistActiveSession() } }
    }
    var activeViewers: Int = 0
    var notifiedWatchersCount: Int = 0
    var sharedWatcherNames: [String] = []
    var sessionId: String?
    var shareLink: String?
    var expiresAt: Date?
    /// Why the last session stopped; nil while one runs or before the first. TASK-468: a Live
    /// ride ends with reason `expired` when its live share ran out of time.
    var lastStopKind: LiveShareStopKind?
    var sessionStartTime: Date?
    var zeroViewersSince: Date?
    var isZeroViewerHibernating: Bool = false

    // Remaining time in seconds (updated for UI)
    var remainingSeconds: Int = 0

    private var pushTimer: Timer?
    private var countdownTimer: Timer?

    // We will keep a reference to the latest location to push
    var latestLocation: CLLocation?

    private var isRetryingAuth = false
    private var lastErrorToastAt = Date.distantPast
    private var isPushInProgress = false
    private var consecutivePushFailures = 0
    private var nextEligiblePushTime = Date.distantPast
    private var lastReportedZeroViewerHibernating: Bool?

    /// TASK-426: viewer presence learned from upload replies, kept with its session so a new
    /// session, a stop or a relaunch starts with nothing known. Not observed: it changes on every
    /// reply, and nothing on screen shows it.
    @ObservationIgnored private var presence: (sessionId: String, track: PresenceTrack)?
    /// TASK-468 item 2: the active session and the stops the relay hasn't confirmed, kept across
    /// a kill (`LiveShareRecovery`).
    @ObservationIgnored private let sessionStore: LiveShareSessionStoring
    @ObservationIgnored let stopQueue: PendingLiveShareStopQueue
    @ObservationIgnored private var didRestoreAfterLaunch = false
    private var isTrackingPaused = false
    private var trackingPauseReason: String?
    private var pausedAnchorCoordinate: CLLocationCoordinate2D?
    private var lastKnownCoordinate: CLLocationCoordinate2D?
    private var lastReportedPausedState: Bool?

    /**
     * Calculates an adaptive, jittered exponential backoff delay for location pushes during live sharing (CIE-003).
     * Progression:
     * - 0 failures: [baseInterval] (standard broadcast cadence, e.g. 5.0s)
     * - 1 failure:  base + 1.0s + jitter
     * - 2 failures: base + 3.0s + jitter
     * - 3 failures: base + 6.0s + jitter
     * - 4+ failures: capped at max([baseInterval], [maxInterval]) (default 15.0s)
     */
    static func computePushBackoffDelay(
        consecutiveFailures: Int,
        baseInterval: TimeInterval = 5.0,
        maxInterval: TimeInterval = 15.0,
        randomProvider: () -> Double = { Double.random(in: 0.0...1.0) }
    ) -> TimeInterval {
        if consecutiveFailures <= 0 { return baseInterval }
        let effectiveMax = max(baseInterval, maxInterval)
        let increments: [TimeInterval] = [1.0, 3.0, 6.0, 10.0]
        let stepIndex = min(consecutiveFailures - 1, increments.count - 1)
        let step = increments[stepIndex]
        let jitter = randomProvider() * 0.5
        return min(effectiveMax, baseInterval + step + jitter)
    }

    // MARK: - Request construction
    private static let requestTimeout: TimeInterval = 15   // parity with Android LiveShareManager (connect/read = 15s)

    /// Builds a POST JSON request for the live-share API with the shared timeout applied.
    static func makeLiveShareRequest(url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.addValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = requestTimeout
        return request
    }

    static func buildStartRequestBody(
        durationMinutes: Int?,
        username: String?,
        watcherUids: [String] = [],
        notifyWatchersOnEnd: Bool = true,
        liveRide: [String: Any]? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [:]
        if let liveRide {
            body["liveRide"] = liveRide
        }
        if let dur = durationMinutes {
            body["durationMinutes"] = dur
        }
        if let cleanUsername = username?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cleanUsername.isEmpty {
            body["username"] = cleanUsername
        }
        var seen = Set<String>()
        var cleanedWatchers: [String] = []
        for raw in watcherUids {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            cleanedWatchers.append(trimmed)
            if cleanedWatchers.count >= maxAutoWatchers { break }
        }
        if !cleanedWatchers.isEmpty {
            body["watcherUids"] = cleanedWatchers
            body["notifyWatchersOnEnd"] = notifyWatchersOnEnd
        }
        return body
    }

    /// TASK-467: the `liveRide` object of a paired start, as Android's `PairedStartRequest`. The
    /// relay creates the Live ride group with the session, so the link and the group always match.
    /// Every value but `activity` and `joinCode` is opaque here: a hash and three sealed envelopes.
    static func buildLiveRidePair(activity: String, tokenHash: String, joinCode: String,
                                  wrappedToken: String, meta: String, roster: String) -> [String: Any] {
        [
            "activity": activity,
            "tokenHash": tokenHash,
            "joinCode": joinCode,
            "wrappedToken": wrappedToken,
            "meta": meta,
            "roster": roster,
        ]
    }

    /// The group a paired start created (`groupId`, `joinCode` next to the session); nil for a plain
    /// start.
    static func parsePairedStart(data: Data) -> (groupId: String, joinCode: String?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let groupId = (json["groupId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !groupId.isEmpty else { return nil }
        let code = (json["joinCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (groupId, (code?.isEmpty ?? true) ? nil : code)
    }

    /// TASK-467: the relay's answer to a paired start while its Live ride switch is off,
    /// `409 {"code":"LIVE_RIDE_DISABLED"}`. Other 409s (a token or code collision) are not it.
    static func isLiveRideDisabled(statusCode: Int, data: Data) -> Bool {
        guard statusCode == 409,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return json["code"] as? String == "LIVE_RIDE_DISABLED"
    }

    static func buildStopRequestBody(
        reason: String?,
        stopKind: LiveShareStopKind = .riderConfirmed,
        notifyWatchersOnEnd: Bool = true,
        distanceKm: Double? = nil
    ) -> [String: Any] {
        let gatedNotify = notifyWatchersOnEnd && stopKind == .riderConfirmed
        var body: [String: Any] = [
            "stopKind": stopKind.rawValue,
            "notifyWatchersOnEnd": gatedNotify,
        ]
        if let reason {
            body["stopReason"] = reason
        }
        if let distanceKm, distanceKm.isFinite, distanceKm >= 0.0 {
            body["distanceKm"] = distanceKm
        }
        return body
    }

    static func parseStartResponse(
        data: Data,
        defaultDurationMinutes: Int?
    ) -> (sessionId: String, shareLink: String, expiresAt: Date, notifiedWatchersCount: Int)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sessionId = json["sessionId"] as? String,
              let shareLink = json["shareLink"] as? String else {
            return nil
        }

        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]

        var newExpiresAt: Date? = nil
        if let expiresStr = json["expiresAt"] as? String {
            newExpiresAt = isoWithFractional.date(from: expiresStr) ?? isoBasic.date(from: expiresStr)
        }
        if newExpiresAt == nil {
            newExpiresAt = Date().addingTimeInterval(TimeInterval((defaultDurationMinutes ?? 1440) * 60))
        }
        let notifiedCount = max(0, (json["notifiedWatchersCount"] as? NSNumber)?.intValue ?? 0)
        return (sessionId, shareLink, newExpiresAt!, notifiedCount)
    }

    static func parseActiveViewers(data: Data, fallback: Int = 0) -> Int {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let num = json["activeViewers"] as? NSNumber else {
            return fallback
        }
        return max(0, num.intValue)
    }

    init(errorLogger: ErrorLogger = CrashlyticsErrorLogger.shared,
         sessionStore: LiveShareSessionStoring = UserDefaultsLiveShareSessionStore(),
         sendStop: @escaping PendingLiveShareStopQueue.Send = LiveSharingManager.sendStop,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
         pairedShareStopped: @escaping (String) -> Void = { GroupRideManager.shared.pairedLiveShareStopped(sessionId: $0) }) {
        self.errorLogger = errorLogger
        self.sessionStore = sessionStore
        self.pairedShareStopped = pairedShareStopped
        self.stopQueue = PendingLiveShareStopQueue(store: sessionStore, send: sendStop, sleep: sleep)
    }

    /// Sends one stored stop with a fresh token: its HTTP status, or nil with no answer or no
    /// signed-in user (only the owner can stop a session).
    static func sendStop(_ stop: PendingLiveShareStop, forceRefreshToken: Bool) async -> Int? {
        guard let user = Auth.auth().currentUser,
              let url = URL(string: APIConfig.LiveShare.stopSession(sessionId: stop.sessionId)) else { return nil }
        let token: String? = await withCheckedContinuation { continuation in
            user.getIDTokenForcingRefresh(forceRefreshToken) { token, _ in continuation.resume(returning: token) }
        }
        guard let token else { return nil }
        var request = makeLiveShareRequest(url: url)
        request.timeoutInterval = 5
        request.httpBody = try? JSONSerialization.data(withJSONObject: buildStopRequestBody(
            reason: stop.reason,
            // An unknown kind ends quietly: only a rider-confirmed stop notifies watchers.
            stopKind: LiveShareStopKind(rawValue: stop.stopKind) ?? .expired,
            notifyWatchersOnEnd: stop.notifyWatchersOnEnd,
            distanceKm: stop.distanceKm))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    private func persistActiveSession() {
        guard isActive, let sessionId, let shareLink, let expiresAt else { return }
        sessionStore.saveActive(PersistedLiveShareSession(
            sessionId: sessionId, shareLink: shareLink, expiresAt: expiresAt,
            startedAt: sessionStartTime ?? Date(), isRideLinked: isRideLinked,
            isLiveSharePrimary: isLiveSharePrimary, notifyWatchersOnEnd: notifyWatchersOnEnd,
            notifiedWatchersCount: notifiedWatchersCount, sharedWatcherNames: sharedWatcherNames,
            allowsJoining: allowsJoining))
    }

    /// TASK-468 item 2, once per launch: after ride recovery, and before the group restores so the
    /// Live ride rebuilds its join link from this session. The share resumes only with its ride;
    /// one whose ride didn't come back is stopped. Stops left unconfirmed are sent again.
    func restoreAfterLaunch(rideResumed: Bool, now: Date = Date()) {
        guard !didRestoreAfterLaunch else { return }
        didRestoreAfterLaunch = true
        stopQueue.startObservingForeground()
        let decision = LiveShareRecovery.decide(
            stored: sessionStore.loadActive(),
            pendingStopIds: Set(sessionStore.loadPendingStops().map(\.sessionId)),
            rideResumed: rideResumed, now: now)
        switch decision {
        case .nothing:
            break
        case .discard:
            sessionStore.clearActive()
        case .abandon(let stop):
            sessionStore.upsertPendingStop(stop, now: now)
            sessionStore.clearActive()
        case .resume(let stored):
            if !isActive && !isStarting { resume(stored, now: now) }
        }
        stopQueue.kick()
    }

    private func resume(_ stored: PersistedLiveShareSession, now: Date) {
        sessionId = stored.sessionId
        shareLink = stored.shareLink
        expiresAt = stored.expiresAt
        sessionStartTime = stored.startedAt
        isRideLinked = stored.isRideLinked
        isLiveSharePrimary = stored.isLiveSharePrimary
        notifyWatchersOnEnd = stored.notifyWatchersOnEnd
        allowsJoining = stored.allowsJoining ?? false
        notifiedWatchersCount = stored.notifiedWatchersCount
        sharedWatcherNames = stored.sharedWatcherNames
        activeViewers = 0
        zeroViewersSince = now
        isZeroViewerHibernating = false
        lastReportedZeroViewerHibernating = false
        remainingSeconds = max(0, Int(stored.expiresAt.timeIntervalSince(now)))
        lastStopKind = nil
        isActive = true
        TrackingManager.shared.noteLiveShareStarted(at: now)
        startTimers()
    }

    // Xcode 26's simulator runtime can synthesize a main-actor-isolated destructor and abort while
    // tearing down under XCTest (same workaround as FeatureFlagsManager). The app's shared instance
    // is never released, so this only matters to tests that make their own.
    nonisolated deinit {}

    private func withAuthToken(forceRefresh: Bool = false, _ completion: @escaping (String?) -> Void) {
        guard let user = Auth.auth().currentUser else {
            completion(nil)
            return
        }
        user.getIDTokenForcingRefresh(forceRefresh) { token, _ in
            completion(token)
        }
    }

    private func applyAuth(_ request: inout URLRequest, token: String?) {
        if let token = token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
    }

    // Helper to get AppStorage values directly with adaptive low-battery/power-save defense (CIE-015)
    private func currentPushSettings() -> (configured: TimeInterval, powerSave: Bool) {
        let val = UserDefaults.standard.integer(forKey: "liveShareFrequency")
        let configured = val == 0 ? 15.0 : TimeInterval(val)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let batteryLevel = Int(UIDevice.current.batteryLevel * 100)
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let effectivePowerSave = Self.isEffectivePowerSave(isOsLowPower: isLowPower, batteryLevel: batteryLevel)
        return (configured, effectivePowerSave)
    }

    private var updateFrequency: TimeInterval {
        let settings = currentPushSettings()
        return Self.evaluateZeroViewerHibernation(
            activeViewers: activeViewers,
            zeroViewersSince: zeroViewersSince ?? sessionStartTime,
            now: Date(),
            configuredInterval: settings.configured,
            isPowerSaveOrLowBattery: settings.powerSave
        ).effectiveInterval
    }

    func presenceTrack(for sessionId: String?) -> PresenceTrack {
        guard let sessionId, let presence, presence.sessionId == sessionId else { return PresenceTrack() }
        return presence.track
    }

    /// TASK-426: records what an upload reply said about viewers, for the session that sent it. A
    /// reply that lands after its session ended or was replaced changes nothing.
    func recordUploadReply(_ data: Data, for sessionId: String, receivedAt: TimeInterval = LivePresence.now()) {
        guard self.sessionId == sessionId else { return }
        presence = (sessionId, presenceTrack(for: sessionId).after(LivePresence.parse(data: data, receivedAt: receivedAt)))
    }

    /// TASK-426: with `rx_live_idle_cadence` on, a fresh confirmed zero held through the grace
    /// period slows uploads to a minute. Unknown, stale or missing presence keeps the shipped
    /// cadence, and the switch off is exactly the shipped behaviour.
    var isIdleMinute: Bool {
        isActive && LivePresence.isIdle(
            enabled: FeatureFlagsManager.shared.isEnabled(.rxLiveIdleCadence),
            track: presenceTrack(for: sessionId),
            now: LivePresence.now()
        )
    }

    private func pushInterval(_ eval: ZeroViewerHibernationEvaluation) -> (interval: TimeInterval, idle: Bool) {
        let idle = isIdleMinute
        return (LivePresence.interval(shipped: eval.effectiveInterval, idle: idle), idle)
    }

    @discardableResult
    private func syncZeroViewerHibernationIfNeeded(now: Date = Date()) -> ZeroViewerHibernationEvaluation {
        let settings = currentPushSettings()
        let eval = Self.evaluateZeroViewerHibernation(
            activeViewers: activeViewers,
            zeroViewersSince: zeroViewersSince ?? sessionStartTime,
            now: now,
            configuredInterval: settings.configured,
            isPowerSaveOrLowBattery: settings.powerSave
        )
        guard isActive else { return eval }
        if zeroViewersSince != eval.zeroViewersSince {
            zeroViewersSince = eval.zeroViewersSince
        }
        if isZeroViewerHibernating != eval.isHibernating {
            isZeroViewerHibernating = eval.isHibernating
        }
        if let id = sessionId, lastReportedZeroViewerHibernating != eval.isHibernating {
            let shouldEmit = eval.isHibernating || (lastReportedZeroViewerHibernating == true)
            lastReportedZeroViewerHibernating = eval.isHibernating
            if shouldEmit {
                TelemetryManager.shared.trackLiveShareZeroViewerHibernation(
                    sessionId: id,
                    isHibernating: eval.isHibernating,
                    idleSeconds: Int(max(0.0, eval.idleDuration).rounded()),
                    // TASK-426: the interval uploads actually use, idle minute included.
                    intervalSeconds: Int(max(0.0, pushInterval(eval).interval).rounded())
                )
            }
        }
        return eval
    }

    func demotePrimaryToRideOnly() {
        isLiveSharePrimary = false
    }

    func startSession(
        durationMinutes: Int?,
        stopOnRideEnd: Bool = false,
        watcherUids: [String] = [],
        isLiveSharePrimary: Bool = false,
        sharedWatcherNames: [String] = [],
        notifyWatchersOnEnd: Bool = true,
        liveRide: [String: Any]? = nil,
        rideEndMark startMark: Int? = nil,
        completion: ((Result<String, LiveShareStartError>) -> Void)? = nil
    ) {
        guard !isActive, !isStarting else { completion?(.failure(.alreadyActive)); return }
        let linkedToRide = (durationMinutes == nil) || stopOnRideEnd
        let startMark = startMark ?? rideEndMark
        // A start sent again after its ride ended.
        guard !linkedToRide || startMark == rideEndMark else { completion?(.failure(.rideEnded)); return }
        lastPairedStart = nil
        guard Auth.auth().currentUser != nil else {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("Sign in to share your live location."),
                style: .warning
            )
            completion?(.failure(.signedOut))
            return
        }
        guard let url = URL(string: APIConfig.LiveShare.startSession) else { completion?(.failure(.invalidResponse)); return }

        isStarting = true
        TrackingManager.shared.noteLiveShareWillStart()
        self.isRideLinked = linkedToRide
        self.isLiveSharePrimary = isLiveSharePrimary
        self.notifyWatchersOnEnd = notifyWatchersOnEnd

        var request = Self.makeLiveShareRequest(url: url)
        let body = Self.buildStartRequestBody(
            durationMinutes: durationMinutes,
            username: Auth.auth().currentUser?.displayName,
            watcherUids: watcherUids,
            notifyWatchersOnEnd: notifyWatchersOnEnd,
            liveRide: liveRide
        )
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        withAuthToken(forceRefresh: true) { [weak self] token in
            guard let self = self else { return }
            guard let token else {
                DispatchQueue.main.async {
                    self.isStarting = false
                    self.isLiveSharePrimary = false
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Your sign-in expired. Please sign in again to share your location."),
                        style: .error
                    )
                    completion?(.failure(.authExpired))
                }
                return
            }
            var authenticatedRequest = request
            self.applyAuth(&authenticatedRequest, token: token)

            URLSession.shared.dataTask(with: authenticatedRequest) { [weak self] data, response, error in
                guard let self = self else { return }

                let httpResponse = response as? HTTPURLResponse
                let code = httpResponse?.statusCode

                if let error = error {
                    self.errorLogger.log("Failed to start live-share session")
                    self.errorLogger.recordError(error)
                    DispatchQueue.main.async {
                        self.isStarting = false
                        self.isLiveSharePrimary = false
                        self.handleTransportError(error)
                        completion?(.failure(.transport))
                    }
                    return
                }

                guard let data = data, let statusCode = code else {
                    DispatchQueue.main.async {
                        self.isStarting = false
                        self.isLiveSharePrimary = false
                        ToastManager.shared.show(message: LocalizationHelper.localized("Invalid response from server"), style: .error)
                        completion?(.failure(.invalidResponse))
                    }
                    return
                }

                if statusCode != 200 {
                    let headerRetryAfter = httpResponse?.value(forHTTPHeaderField: "Retry-After")
                        .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    let bodyRetryAfter: TimeInterval? = {
                        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let raw = json["retryAfterSec"] as? NSNumber else { return nil }
                        return raw.doubleValue
                    }()
                    let retryAfter = headerRetryAfter ?? bodyRetryAfter
                    let liveRideDisabled = liveRide != nil && Self.isLiveRideDisabled(statusCode: statusCode, data: data)
                    DispatchQueue.main.async {
                        self.isStarting = false
                        self.isLiveSharePrimary = false
                        if liveRideDisabled {
                            completion?(.failure(.liveRideDisabled))
                            return
                        }
                        if statusCode == 401 || statusCode == 403 || statusCode == 429 {
                            ToastManager.shared.show(
                                message: LiveShareError.message(
                                    statusCode: statusCode,
                                    error: nil,
                                    retryAfterSeconds: retryAfter
                                ),
                                style: .error
                            )
                        } else {
                            self.handleHTTPError(statusCode)
                        }
                        completion?(.failure(.http(statusCode: statusCode, retryAfterSeconds: retryAfter)))
                    }
                    return
                }

                if let parsed = Self.parseStartResponse(data: data, defaultDurationMinutes: durationMinutes) {
                    let paired = liveRide == nil ? nil : Self.parsePairedStart(data: data)
                    DispatchQueue.main.async {
                        guard !self.endIfRideEnded(whileStarting: parsed.sessionId, linkedToRide: linkedToRide,
                                                   startMark: startMark) else {
                            completion?(.failure(.rideEnded))
                            return
                        }
                        if let paired {
                            self.lastPairedStart = PairedLiveShareStart(
                                sessionId: parsed.sessionId, groupId: paired.groupId, joinCode: paired.joinCode)
                        }
                        let startedAt = Date()
                        self.sessionId = parsed.sessionId
                        self.shareLink = parsed.shareLink
                        self.expiresAt = parsed.expiresAt
                        self.sessionStartTime = startedAt
                        self.activeViewers = 0
                        self.zeroViewersSince = startedAt
                        self.isZeroViewerHibernating = false
                        self.lastReportedZeroViewerHibernating = false
                        self.notifiedWatchersCount = parsed.notifiedWatchersCount
                        self.sharedWatcherNames = sharedWatcherNames
                        self.remainingSeconds = max(0, Int(parsed.expiresAt.timeIntervalSinceNow))
                        self.lastStopKind = nil
                        self.isStarting = false
                        self.isActive = true
                        self.persistActiveSession()
                        TrackingManager.shared.noteLiveShareStarted(at: self.sessionStartTime ?? Date())

                        TelemetryManager.shared.trackLiveShareStarted(
                            shareId: parsed.sessionId,
                            recipientCount: parsed.notifiedWatchersCount
                        )
                        if self.notifyWatchersOnEnd && parsed.notifiedWatchersCount > 0 {
                            TelemetryManager.shared.trackTripAssuranceEnabled(watcherCount: parsed.notifiedWatchersCount)
                        }

                        ToastManager.shared.show(message: LocalizationHelper.localized("Live sharing started"), style: .success)

                        if let loc = self.latestLocation {
                            self.pushLocation(loc)
                        } else if let loc = TrackingManager.shared.points.last {
                            self.pushLocation(loc)
                        }

                        self.startTimers()
                        completion?(.success(parsed.sessionId))
                    }
                } else {
                    self.errorLogger.log("Failed to parse live-share start-session response")
                    DispatchQueue.main.async {
                        self.isStarting = false
                        self.isLiveSharePrimary = false
                        ToastManager.shared.show(message: LocalizationHelper.localized("Failed to parse sharing session"), style: .error)
                        completion?(.failure(.invalidResponse))
                    }
                }
            }.resume()
        }
    }

    /// `startSession` for callers that need its result before going on (TASK-468: the Live ride
    /// builds its link from the session). Returns the session id once it's active.
    func startSessionAndWait(
        durationMinutes: Int?,
        stopOnRideEnd: Bool = false,
        watcherUids: [String] = [],
        isLiveSharePrimary: Bool = false,
        sharedWatcherNames: [String] = [],
        notifyWatchersOnEnd: Bool = true,
        liveRide: [String: Any]? = nil,
        rideEndMark: Int? = nil
    ) async -> Result<String, LiveShareStartError> {
        await withCheckedContinuation { continuation in
            startSession(durationMinutes: durationMinutes, stopOnRideEnd: stopOnRideEnd, watcherUids: watcherUids,
                         isLiveSharePrimary: isLiveSharePrimary, sharedWatcherNames: sharedWatcherNames,
                         notifyWatchersOnEnd: notifyWatchersOnEnd, liveRide: liveRide,
                         rideEndMark: rideEndMark) { continuation.resume(returning: $0) }
        }
    }

    /// TASK-467: what the last paired start created, read by `PairedLiveRideBackend` right after
    /// `startSessionAndWait` returns. Nil after a plain start.
    private(set) var lastPairedStart: PairedLiveShareStart?

    /// What a Live ride reads from the live share (`LiveRideMerge`).
    var liveRideSnapshot: LiveShareSnapshot {
        LiveShareSnapshot(isActive: isActive, isExpired: !isActive && lastStopKind == .expired,
                          sessionId: sessionId, activeViewers: activeViewers,
                          expiresAtMillis: expiresAt.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0,
                          notifiedWatchersCount: notifiedWatchersCount,
                          sharedWatcherNames: sharedWatcherNames,
                          allowsJoining: allowsJoining)
    }

    /// Counts the rides that ended since launch. Taken before a share starts, it tells whether the
    /// share's ride ended meanwhile (SCOPE 1.9.9 E1, as Android `LiveShareManager.rideEndMark`).
    private(set) var rideEndMark = 0

    /// The ride on this phone has ended, however it ended: a share linked to it ends now. One that is
    /// still starting is ended as soon as the relay answers (`endIfRideEnded`).
    func rideEnded(
        reason: String,
        stopKind: LiveShareStopKind = .riderConfirmed,
        notifyWatchersOnEndOverride: Bool? = nil,
        distanceKm: Double? = nil
    ) {
        rideEndMark += 1
        guard isActive, isRideLinked else { return }
        stopSession(reason: reason, stopKind: stopKind,
                    notifyWatchersOnEndOverride: notifyWatchersOnEndOverride, distanceKm: distanceKm)
    }

    /// The relay has just created `sessionId`. If its ride ended while it was starting, it must not go
    /// live: its stop is stored and sent, and nothing is shown. True when it was ended.
    func endIfRideEnded(whileStarting sessionId: String, linkedToRide: Bool, startMark: Int) -> Bool {
        guard linkedToRide, startMark != rideEndMark else { return false }
        stopQueue.enqueue(PendingLiveShareStop(
            sessionId: sessionId, reason: "Ride ended while sharing was starting.",
            stopKind: LiveShareStopKind.riderConfirmed.rawValue,
            notifyWatchersOnEnd: notifyWatchersOnEnd, distanceKm: nil, queuedAt: Date()))
        isStarting = false
        isLiveSharePrimary = false
        notifyWatchersOnEnd = true
        return true
    }

    /// Tells the group this phone hosts with the share that the share stopped, so it ends here
    /// too (`GroupRideManager.pairedLiveShareStopped`). An expired share's group expires with it
    /// on the relay, which says so itself.
    private let pairedShareStopped: (String) -> Void

    func stopSession(
        reason: String = "Share session ended manually.",
        stopKind: LiveShareStopKind = .riderConfirmed,
        notifyWatchersOnEndOverride: Bool? = nil,
        distanceKm: Double? = nil
    ) {
        let effectiveNotifyOnEnd = (notifyWatchersOnEndOverride ?? notifyWatchersOnEnd) && stopKind == .riderConfirmed
        let watcherCountSnapshot = notifiedWatchersCount
        // TASK-468 item 2: the stop is stored before the session is forgotten, and sent until the
        // relay confirms it (offline, or killed before it went out).
        if let sessionId {
            stopQueue.enqueue(PendingLiveShareStop(
                sessionId: sessionId, reason: reason, stopKind: stopKind.rawValue,
                notifyWatchersOnEnd: effectiveNotifyOnEnd, distanceKm: distanceKm, queuedAt: Date()))
        }
        sessionStore.clearActive()
        if let sessionId, stopKind != .expired { pairedShareStopped(sessionId) }

        DispatchQueue.main.async {
            if self.isActive || self.sessionStartTime != nil {
                TrackingManager.shared.noteLiveShareEnded(at: Date())
            }
            if let id = self.sessionId, let startTime = self.sessionStartTime {
                let duration = Int(Date().timeIntervalSince(startTime))
                TelemetryManager.shared.trackLiveShareEnded(shareId: id, durationSeconds: duration)
                if effectiveNotifyOnEnd && watcherCountSnapshot > 0 {
                    TelemetryManager.shared.trackTripAssuranceEndSent(
                        stopKind: stopKind.rawValue,
                        watcherCount: watcherCountSnapshot
                    )
                }
            }
            if self.isActive || self.sessionId != nil { self.lastStopKind = stopKind }
            self.isActive = false
            self.isStarting = false
            self.isLiveSharePrimary = false
            self.notifyWatchersOnEnd = true
            self.allowsJoining = true
            self.activeViewers = 0
            self.notifiedWatchersCount = 0
            self.sharedWatcherNames = []
            self.remainingSeconds = 0
            self.sessionId = nil
            self.shareLink = nil
            self.expiresAt = nil
            self.sessionStartTime = nil
            self.zeroViewersSince = nil
            self.isZeroViewerHibernating = false
            self.lastReportedZeroViewerHibernating = nil
            self.isRetryingAuth = false
            self.isTrackingPaused = false
            self.trackingPauseReason = nil
            self.pausedAnchorCoordinate = nil
            self.lastKnownCoordinate = nil
            self.lastReportedPausedState = nil
            self.stopTimers()
        }
    }

    func endSessionAwaitingAuth(
        reason: String,
        stopKind: LiveShareStopKind = .riderConfirmed,
        notifyWatchersOnEndOverride: Bool? = nil,
        distanceKm: Double? = nil
    ) async {
        guard isActive, let id = sessionId else { return }
        let effectiveNotifyOnEnd = (notifyWatchersOnEndOverride ?? notifyWatchersOnEnd) && stopKind == .riderConfirmed
        let watcherCountSnapshot = notifiedWatchersCount
        // TASK-468 item 2: stored first, then one try while the token still works.
        let stop = PendingLiveShareStop(
            sessionId: id, reason: reason, stopKind: stopKind.rawValue,
            notifyWatchersOnEnd: effectiveNotifyOnEnd, distanceKm: distanceKm, queuedAt: Date())
        sessionStore.upsertPendingStop(stop)
        sessionStore.clearActive()
        if stopKind != .expired { pairedShareStopped(id) }
        await stopQueue.sendNow(stop)
        await MainActor.run {
            TrackingManager.shared.noteLiveShareEnded(at: Date())
            let duration = self.sessionStartTime.map { Int(Date().timeIntervalSince($0)) } ?? 0
            TelemetryManager.shared.trackLiveShareEnded(shareId: id, durationSeconds: duration)
            if effectiveNotifyOnEnd && watcherCountSnapshot > 0 {
                TelemetryManager.shared.trackTripAssuranceEndSent(
                    stopKind: stopKind.rawValue,
                    watcherCount: watcherCountSnapshot
                )
            }
            if self.isActive || self.sessionId != nil { self.lastStopKind = stopKind }
            self.isActive = false
            self.isStarting = false
            self.isLiveSharePrimary = false
            self.notifyWatchersOnEnd = true
            self.allowsJoining = true
            self.activeViewers = 0
            self.notifiedWatchersCount = 0
            self.sharedWatcherNames = []
            self.remainingSeconds = 0
            self.sessionId = nil
            self.shareLink = nil
            self.expiresAt = nil
            self.sessionStartTime = nil
            self.zeroViewersSince = nil
            self.isZeroViewerHibernating = false
            self.lastReportedZeroViewerHibernating = nil
            self.isRetryingAuth = false
            self.isTrackingPaused = false
            self.trackingPauseReason = nil
            self.pausedAnchorCoordinate = nil
            self.lastKnownCoordinate = nil
            self.lastReportedPausedState = nil
            self.stopTimers()
            self.isPushInProgress = false
            self.consecutivePushFailures = 0
            self.nextEligiblePushTime = .distantPast
        }
    }

    private func startTimers() {
        stopTimers()

        // Push Timer: Evaluates every 1.0s to honor backoff delays and single in-flight concurrency cleanly
        pushTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, self.isActive, !self.isPushInProgress, Date() >= self.nextEligiblePushTime else { return }
            self.syncZeroViewerHibernationIfNeeded()
            let trackingState = TrackingManager.shared.state
            let isManualOrStoragePaused = trackingState == .paused || trackingState == .storageLow
            let isAutoPaused = trackingState == .tracking && TrackingManager.shared.isAutoPaused
            let effectivePaused = self.isTrackingPaused || isManualOrStoragePaused || isAutoPaused
            let effectiveReason: String? = if isManualOrStoragePaused {
                "manual"
            } else if isAutoPaused {
                "auto"
            } else if effectivePaused {
                self.trackingPauseReason
            } else {
                nil
            }
            if (trackingState == .tracking || isManualOrStoragePaused),
               let baseLoc = self.latestLocation ?? TrackingManager.shared.points.last {
                let pushLoc: CLLocation = if effectivePaused {
                    CLLocation(
                        coordinate: self.pausedAnchorCoordinate ?? baseLoc.coordinate,
                        altitude: baseLoc.altitude,
                        horizontalAccuracy: baseLoc.horizontalAccuracy,
                        verticalAccuracy: baseLoc.verticalAccuracy,
                        course: -1,
                        speed: 0,
                        timestamp: Date()
                    )
                } else {
                    baseLoc
                }
                self.pushLocation(pushLoc, isPaused: effectivePaused, pauseReason: effectiveReason)
            }
        }

        // UI Countdown Timer
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, let expiresAt = self.expiresAt else { return }
            let remaining = Int(expiresAt.timeIntervalSinceNow)

            DispatchQueue.main.async {
                if remaining <= 0 {
                    let durStr = "the configured duration"
                    self.stopSession(reason: "Max share duration reached (\(durStr)).", stopKind: .expired)
                } else {
                    self.remainingSeconds = remaining
                }
            }
        }
    }

    private func stopTimers() {
        pushTimer?.invalidate()
        pushTimer = nil
        countdownTimer?.invalidate()
        countdownTimer = nil
        isPushInProgress = false
        consecutivePushFailures = 0
        nextEligiblePushTime = .distantPast
    }

    func updateLatestLocation(_ location: CLLocation) {
        updateTrackingLocation(location, isPaused: false, pauseReason: nil)
    }

    func updateTrackingLocation(
        _ location: CLLocation?,
        isPaused: Bool,
        pauseReason: String? = nil
    ) {
        let normalizedReason: String? = if isPaused {
            switch pauseReason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "auto": "auto"
            case "manual": "manual"
            default: nil
            }
        } else {
            nil
        }

        if isPaused {
            if pausedAnchorCoordinate == nil {
                pausedAnchorCoordinate = lastKnownCoordinate ?? location?.coordinate ?? latestLocation?.coordinate
            }
            if let anchor = pausedAnchorCoordinate {
                let base = location ?? latestLocation
                latestLocation = CLLocation(
                    coordinate: anchor,
                    altitude: base?.altitude ?? 0,
                    horizontalAccuracy: base?.horizontalAccuracy ?? 0,
                    verticalAccuracy: base?.verticalAccuracy ?? -1,
                    course: -1,
                    speed: 0,
                    timestamp: Date()
                )
            } else if let location {
                latestLocation = location
            }
        } else {
            pausedAnchorCoordinate = nil
            if let location {
                lastKnownCoordinate = location.coordinate
                latestLocation = location
            }
        }

        let previousPaused = isTrackingPaused
        let previousReason = trackingPauseReason
        isTrackingPaused = isPaused
        trackingPauseReason = normalizedReason
        let transitioned = (lastReportedPausedState != isPaused)
            || (previousPaused != isPaused)
            || (isPaused && previousReason != normalizedReason)
        lastReportedPausedState = isPaused

        if isActive && transitioned {
            nextEligiblePushTime = .distantPast
            if let pushLoc = latestLocation, !isPushInProgress {
                pushLocation(pushLoc, isPaused: isPaused, pauseReason: normalizedReason)
            }
        }
    }

    func syncPauseState(isPaused: Bool, pauseReason: String? = nil) {
        updateTrackingLocation(nil, isPaused: isPaused, pauseReason: pauseReason)
    }

    /// Battery level threshold (percentage) at or below which power save cadence is enforced.
    static let lowBatteryThresholdPercent = 15

    /// Minimum broadcast interval (15s) enforced when device is in low battery or power save mode.
    static let powerSaveMinInterval: TimeInterval = 15.0

    /// Minimum heartbeat interval (45s) while paused so viewers stay live without false signal-lost warnings while saving battery.
    static let pausedKeepaliveMinInterval: TimeInterval = 45.0

    /// Resolves whether power save mode should be active based on OS low power mode
    /// and low battery threshold (<= 15%).
    static func isEffectivePowerSave(isOsLowPower: Bool, batteryLevel: Int) -> Bool {
        if isOsLowPower { return true }
        if batteryLevel >= 0 && batteryLevel <= lowBatteryThresholdPercent { return true }
        return false
    }

    /// Computes the adaptive interval for location pushes (CIE-015).
    /// When in power saving mode or low battery (<= 15%), updates are throttled
    /// to at least `powerSaveMinInterval` (15s) to defend the rider's remaining battery.
    static func computeAdaptiveInterval(
        configuredInterval: TimeInterval,
        isPowerSaveOrLowBattery: Bool
    ) -> TimeInterval {
        if isPowerSaveOrLowBattery {
            return max(configuredInterval, powerSaveMinInterval)
        }
        return configuredInterval
    }

    static let zeroViewerHibernationThreshold: TimeInterval = 600.0
    static let zeroViewerHibernationInterval: TimeInterval = 30.0

    static func evaluateZeroViewerHibernation(
        activeViewers: Int,
        zeroViewersSince: Date?,
        now: Date = Date(),
        configuredInterval: TimeInterval = 10.0,
        isPowerSaveOrLowBattery: Bool = false,
        threshold: TimeInterval = zeroViewerHibernationThreshold,
        hibernationInterval: TimeInterval = zeroViewerHibernationInterval
    ) -> ZeroViewerHibernationEvaluation {
        let baseInterval = computeAdaptiveInterval(
            configuredInterval: configuredInterval,
            isPowerSaveOrLowBattery: isPowerSaveOrLowBattery
        )
        if activeViewers > 0 {
            return ZeroViewerHibernationEvaluation(
                isHibernating: false,
                zeroViewersSince: nil,
                idleDuration: 0.0,
                effectiveInterval: baseInterval
            )
        }
        let anchor = zeroViewersSince ?? now
        let idleDuration = max(0.0, now.timeIntervalSince(anchor))
        let isHibernating = idleDuration >= threshold
        return ZeroViewerHibernationEvaluation(
            isHibernating: isHibernating,
            zeroViewersSince: anchor,
            idleDuration: idleDuration,
            effectiveInterval: isHibernating ? max(baseInterval, hibernationInterval) : baseInterval
        )
    }

    static func buildZeroViewerHibernationTelemetryPayload(
        sessionId: String,
        isHibernating: Bool,
        idleDuration: TimeInterval,
        interval: TimeInterval,
        platform: String = "ios"
    ) -> [String: Any] {
        [
            "session_id": sessionId,
            "sessionId": sessionId,
            "is_hibernating": isHibernating,
            "idle_seconds": Int(max(0.0, idleDuration).rounded()),
            "interval_seconds": Int(max(0.0, interval).rounded()),
            "platform": platform
        ]
    }

    static func buildPushLocationBody(
        loc: CLLocation,
        batteryLevel: Int,
        isLowPower: Bool,
        isPaused: Bool = false,
        pauseReason: String? = nil
    ) -> [String: Any] {
        let effectivePowerSave = isEffectivePowerSave(isOsLowPower: isLowPower, batteryLevel: batteryLevel)
        let sanitizedSpeed = isPaused ? 0.0 : max(loc.speed * 3.6, 0) // km/h
        var body: [String: Any] = [
            "lat": loc.coordinate.latitude,
            "lng": loc.coordinate.longitude,
            "batteryLevel": batteryLevel >= 0 ? batteryLevel : 100, // Handle simulator returning -1
            "speed": sanitizedSpeed,
            "powerSaveMode": effectivePowerSave,
            "isPaused": isPaused,
            "timestamp": ISO8601DateFormatter().string(from: loc.timestamp)
        ]
        if !isPaused {
            body["sampledAtMs"] = Int64(loc.timestamp.timeIntervalSince1970 * 1000)
        }
        if isPaused {
            let normalized = pauseReason?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalized == "auto" || normalized == "manual" {
                body["pauseReason"] = normalized
            }
        } else if loc.course >= 0 {
            // Only include heading when CLLocation course is valid (>= 0) and rider is not paused.
            // Negative course indicates undetermined heading (e.g. stationary device),
            // matching Android's location.hasBearing() contract and avoiding falsely locking the server to North.
            body["heading"] = loc.course
        }
        return body
    }

    private func pushLocation(
        _ loc: CLLocation,
        isPaused: Bool = false,
        pauseReason: String? = nil,
        isRetry: Bool = false
    ) {
        guard let sessionId = sessionId, let url = URL(string: APIConfig.LiveShare.locationPush(sessionId: sessionId)) else { return }

        if let expiresAt = expiresAt, Date() > expiresAt {
            stopSession(reason: "Share window elapsed.", stopKind: .expired)
            return
        }

        guard !isPushInProgress || isRetry else { return }
        isPushInProgress = true

        var request = Self.makeLiveShareRequest(url: url)

        // Fetch battery level
        UIDevice.current.isBatteryMonitoringEnabled = true
        let batteryLevel = Int(UIDevice.current.batteryLevel * 100)
        let body = Self.buildPushLocationBody(
            loc: loc,
            batteryLevel: batteryLevel,
            isLowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isPaused: isPaused,
            pauseReason: pauseReason
        )

        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        withAuthToken(forceRefresh: isRetry) { [weak self] token in
            guard let self = self else { return }
            guard let token = token, !token.isEmpty else {
                DispatchQueue.main.async {
                    self.isPushInProgress = false
                    self.isRetryingAuth = false
                    self.consecutivePushFailures += 1
                    self.nextEligiblePushTime = self.computeNextPushFailureTime()
                    self.handleHTTPError(401)
                }
                return
            }
            var authenticatedRequest = request
            self.applyAuth(&authenticatedRequest, token: token)

            URLSession.shared.dataTask(with: authenticatedRequest) { [weak self] data, response, error in
                guard let self = self else { return }

                let httpResponse = response as? HTTPURLResponse
                let code = httpResponse?.statusCode

                DispatchQueue.main.async {
                    if let error = error {
                        self.isPushInProgress = false
                        self.isRetryingAuth = false
                        self.consecutivePushFailures += 1
                        self.nextEligiblePushTime = self.computeNextPushFailureTime()
                        self.handleTransportError(error)
                        return
                    }

                    switch code {
                    case .some(200...299):
                        let now = Date()
                        self.isRetryingAuth = false
                        self.consecutivePushFailures = 0
                        self.isPushInProgress = false
                        if self.isActive, let data {
                            let viewers = Self.parseActiveViewers(data: data, fallback: self.activeViewers)
                            self.activeViewers = viewers
                            self.zeroViewersSince = viewers > 0 ? nil : (self.zeroViewersSince ?? self.sessionStartTime ?? now)
                            self.recordUploadReply(data, for: sessionId)
                        } else if self.isActive {
                            // TASK-426: a 200 with no body confirms nothing, as on Android, where
                            // an empty body parses as unknown and clears the run.
                            self.recordUploadReply(Data(), for: sessionId)
                        }
                        let eval = self.syncZeroViewerHibernationIfNeeded(now: now)
                        let interval = self.pushInterval(eval).interval
                        let nextInterval = isPaused ? max(interval, Self.pausedKeepaliveMinInterval) : interval
                        self.nextEligiblePushTime = now.addingTimeInterval(nextInterval)
                    case .some(404):
                        self.isPushInProgress = false
                        self.isRetryingAuth = false
                        ToastManager.shared.show(message: LocalizationHelper.localized("Live sharing expired"), style: .error)
                        self.stopSession(reason: "Session expired on server.", stopKind: .expired)
                    case .some(401):
                        if isRetry {
                            self.isPushInProgress = false
                            self.isRetryingAuth = false
                            ToastManager.shared.show(message: LiveShareError.message(statusCode: 401, error: nil), style: .error)
                            self.stopSession(reason: "Authentication expired.", stopKind: .expired)
                        } else if !self.isRetryingAuth {
                            self.isRetryingAuth = true
                            self.pushLocation(loc, isPaused: isPaused, pauseReason: pauseReason, isRetry: true)
                        } else {
                            self.isPushInProgress = false
                            self.isRetryingAuth = false
                        }
                    default:
                        self.isPushInProgress = false
                        self.isRetryingAuth = false
                        self.consecutivePushFailures += 1
                        self.nextEligiblePushTime = self.computeNextPushFailureTime()
                        self.handleHTTPError(code)
                    }
                }
            }.resume()
        }
    }

    private func computeNextPushFailureTime(now: Date = Date()) -> Date {
        let eval = syncZeroViewerHibernationIfNeeded(now: now)
        let push = pushInterval(eval)
        let base = push.interval
        let maxDelay = max(15.0, base + ((eval.isHibernating || push.idle) ? 15.0 : 0.0))
        let delay = Self.computePushBackoffDelay(
            consecutiveFailures: consecutivePushFailures,
            baseInterval: base,
            maxInterval: maxDelay
        )
        return now.addingTimeInterval(delay)
    }

    private func handleTransportError(_ error: Error) {
        showThrottledError(message: LiveShareError.message(statusCode: nil, error: error))
    }

    private func handleHTTPError(_ statusCode: Int?) {
        showThrottledError(message: LiveShareError.message(statusCode: statusCode, error: nil))
    }

    private func showThrottledError(message: String) {
        if Date().timeIntervalSince(lastErrorToastAt) > 30 {
            lastErrorToastAt = Date()
            ToastManager.shared.show(message: message, style: .error)
        }
    }
}

struct ZeroViewerHibernationEvaluation: Equatable {
    let isHibernating: Bool
    let zeroViewersSince: Date?
    let idleDuration: TimeInterval
    let effectiveInterval: TimeInterval
}

enum LiveShareError {
    /// Mirrors Android LiveShareManager.formatGracefulError.
    static func message(statusCode: Int?, error: Error?, retryAfterSeconds: TimeInterval? = nil) -> String {
        if statusCode == 401 || statusCode == 403 {
            return LocalizationHelper.localized("Your sign-in expired. Please sign in again to share your location.")
        }
        if statusCode == 429 {
            if let retryAfterSeconds, retryAfterSeconds >= 3600 {
                return LocalizationHelper.localized("You've reached the daily live share limit. Please try again later.")
            }
            return LocalizationHelper.localized("Too many live share links created recently. Please wait a few minutes and try again.")
        }
        if let code = statusCode, [404, 500, 502, 503].contains(code) {
            return LocalizationHelper.localized("Live sharing service is temporarily unavailable. Please try again later.")
        }
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .notConnectedToInternet, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return LocalizationHelper.localized("Unable to reach live share server. Please check your internet connection and try again.")
            case .timedOut, .networkConnectionLost:
                return LocalizationHelper.localized("Connection timed out. Please check your internet connection and try again.")
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return LocalizationHelper.localized("Secure connection to live sharing server failed. Please try again.")
            default: break
            }
        }
        return LocalizationHelper.localized("Unable to connect to live share service. Please check your network connection.")
    }
}

/// TASK-467: the group a paired `POST /api/track/start` created with the session.
struct PairedLiveShareStart: Equatable {
    let sessionId: String
    let groupId: String
    let joinCode: String?
}
