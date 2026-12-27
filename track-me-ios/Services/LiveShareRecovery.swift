import Foundation
import UIKit

// TASK-468 item 2 (Product 27 Dec 07:05, as Android #105): the live share outlives an app kill.
// The active session comes back when its ride does. A stop the server never confirmed (offline,
// or the app died first) is kept and sent again until it is.

/// What the app keeps of its active live share.
nonisolated struct PersistedLiveShareSession: Codable, Equatable, Sendable {
    var sessionId: String
    var shareLink: String
    var expiresAt: Date
    var startedAt: Date
    var isRideLinked: Bool
    var isLiveSharePrimary: Bool
    var notifyWatchersOnEnd: Bool
    var notifiedWatchersCount: Int
    var sharedWatcherNames: [String]
    /// "Let friends join" for this share (TASK-468). A record without it comes back watch only.
    var allowsJoining: Bool? = nil
}

/// A stop the server has not confirmed yet, with what its request body needs.
nonisolated struct PendingLiveShareStop: Codable, Equatable, Sendable {
    var sessionId: String
    var reason: String
    var stopKind: String
    var notifyWatchersOnEnd: Bool
    var distanceKm: Double?
    var queuedAt: Date
}

protocol LiveShareSessionStoring: AnyObject {
    func loadActive() -> PersistedLiveShareSession?
    func saveActive(_ session: PersistedLiveShareSession)
    func clearActive()
    func loadPendingStops() -> [PendingLiveShareStop]
    func savePendingStops(_ stops: [PendingLiveShareStop])
}

enum LiveShareRecovery {
    /// A stop older than this is dropped: the relay has ended the session by then (shares last
    /// at most 4 hours), and a stop that can never be sent (signed out) must not retry forever.
    static let pendingStopMaxAge: TimeInterval = 24 * 60 * 60
    static let maxPendingStops = 20

    enum Decision: Equatable {
        case nothing
        /// Expired, or its stop is already queued: forget it.
        case discard
        case resume(PersistedLiveShareSession)
        /// The ride didn't come back, so nothing would post positions: stop it on the server.
        case abandon(PendingLiveShareStop)
    }

    /// What to do at launch with the share the app was killed with. It resumes only with its
    /// ride. An abandoned share ends as `expired`, which sends trusted watchers no "ended" notice:
    /// the rider never confirmed the trip ended.
    static func decide(stored: PersistedLiveShareSession?, pendingStopIds: Set<String>,
                       rideResumed: Bool, now: Date) -> Decision {
        guard let stored else { return .nothing }
        if pendingStopIds.contains(stored.sessionId) || stored.expiresAt <= now { return .discard }
        if rideResumed { return .resume(stored) }
        return .abandon(PendingLiveShareStop(
            sessionId: stored.sessionId, reason: "App closed; ride not resumed.",
            stopKind: LiveShareStopKind.expired.rawValue, notifyWatchersOnEnd: false,
            distanceKm: nil, queuedAt: now))
    }

    enum StopOutcome: Equatable { case confirmed, refreshTokenAndRetry, retryLater }

    /// A stop is done once the relay confirms it or no longer has the session (404, 410). A
    /// rejected token is refreshed once. Anything else, or no answer, is retried.
    static func outcome(statusCode: Int?, alreadyRefreshed: Bool) -> StopOutcome {
        switch statusCode {
        case .some(200...299), .some(404), .some(410): return .confirmed
        case .some(401), .some(403): return alreadyRefreshed ? .retryLater : .refreshTokenAndRetry
        default: return .retryLater
        }
    }

    /// The stops still worth sending: one per session, the newest kept, none too old.
    static func pruned(_ stops: [PendingLiveShareStop], now: Date) -> [PendingLiveShareStop] {
        var seen = Set<String>()
        let fresh = stops.reversed().filter { stop in
            guard now.timeIntervalSince(stop.queuedAt) < pendingStopMaxAge else { return false }
            return seen.insert(stop.sessionId).inserted
        }
        return Array(fresh.prefix(maxPendingStops).reversed())
    }
}

extension LiveShareSessionStoring {
    func upsertPendingStop(_ stop: PendingLiveShareStop, now: Date = Date()) {
        savePendingStops(LiveShareRecovery.pruned(loadPendingStops() + [stop], now: now))
    }

    func removePendingStop(sessionId: String) {
        savePendingStops(loadPendingStops().filter { $0.sessionId != sessionId })
    }
}

/// UserDefaults, written at once. Unreadable data counts as nothing stored (fails closed).
final class UserDefaultsLiveShareSessionStore: LiveShareSessionStoring {
    static let activeKey = "liveShare.activeSession.v1"
    static let pendingStopsKey = "liveShare.pendingStops.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func loadActive() -> PersistedLiveShareSession? {
        guard let data = defaults.data(forKey: Self.activeKey) else { return nil }
        guard let session = try? JSONDecoder().decode(PersistedLiveShareSession.self, from: data) else {
            defaults.removeObject(forKey: Self.activeKey)
            return nil
        }
        return session
    }

    func saveActive(_ session: PersistedLiveShareSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        defaults.set(data, forKey: Self.activeKey)
    }

    func clearActive() {
        defaults.removeObject(forKey: Self.activeKey)
    }

    func loadPendingStops() -> [PendingLiveShareStop] {
        guard let data = defaults.data(forKey: Self.pendingStopsKey) else { return [] }
        guard let stops = try? JSONDecoder().decode([PendingLiveShareStop].self, from: data) else {
            defaults.removeObject(forKey: Self.pendingStopsKey)
            return []
        }
        return stops
    }

    func savePendingStops(_ stops: [PendingLiveShareStop]) {
        if stops.isEmpty {
            defaults.removeObject(forKey: Self.pendingStopsKey)
        } else if let data = try? JSONEncoder().encode(stops) {
            defaults.set(data, forKey: Self.pendingStopsKey)
        }
    }
}

final class InMemoryLiveShareSessionStore: LiveShareSessionStoring {
    var active: PersistedLiveShareSession?
    var pendingStops: [PendingLiveShareStop] = []

    func loadActive() -> PersistedLiveShareSession? { active }
    func saveActive(_ session: PersistedLiveShareSession) { active = session }
    func clearActive() { active = nil }
    func loadPendingStops() -> [PendingLiveShareStop] { pendingStops }
    func savePendingStops(_ stops: [PendingLiveShareStop]) { pendingStops = stops }
}

/// Sends the stored stops until the relay confirms each one, as Android #105 does: a pass runs right
/// away, then after 2, 4, 8 and 15 seconds, then every 30 seconds for as long as any is left (a stop
/// a day old is dropped). Launch, a new stop and every return to the foreground send again at once,
/// waking the wait.
final class PendingLiveShareStopQueue {
    static let backoffSeconds: [TimeInterval] = [2, 4, 8, 15, 30]

    /// The wait after the given failed pass: the schedule, then its last step for good.
    static func retryDelay(afterAttempt attempt: Int) -> TimeInterval {
        backoffSeconds[min(attempt, backoffSeconds.count - 1)]
    }

    /// Sends one stop: the HTTP status, or nil when there was no answer (or no signed-in user).
    typealias Send = (_ stop: PendingLiveShareStop, _ forceRefreshToken: Bool) async -> Int?

    private let store: LiveShareSessionStoring
    private let send: Send
    private let sleep: (TimeInterval) async -> Void
    private let now: () -> Date
    private var loop: Task<Void, Never>?
    private var waiting: Task<Void, Never>?
    private var needsAnotherRun = false
    private var foregroundObserver: NSObjectProtocol?

    init(store: LiveShareSessionStoring, send: @escaping Send,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.send = send
        self.sleep = sleep
        self.now = now
    }

    var isRunning: Bool { loop != nil }

    /// Stores the stop (before the caller forgets the session) and starts sending it.
    func enqueue(_ stop: PendingLiveShareStop) {
        store.upsertPendingStop(stop)
        kick()
    }

    func kick() {
        if loop != nil {
            needsAnotherRun = true
            waiting?.cancel()
            return
        }
        let stops = LiveShareRecovery.pruned(store.loadPendingStops(), now: now())
        store.savePendingStops(stops)
        guard !stops.isEmpty else { return }
        loop = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.needsAnotherRun = false
                await self.run()
            } while self.needsAnotherRun
            self.loop = nil
        }
    }

    /// Waits for the current run, for tests.
    func settle() async {
        await loop?.value
    }

    func startObservingForeground() {
        guard foregroundObserver == nil else { return }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.kick() }
        }
    }

    /// One try at one stop, awaited (signing out goes on after it). It stays stored, for the next
    /// launch or foreground, unless the relay confirms it.
    func sendNow(_ stop: PendingLiveShareStop) async {
        store.upsertPendingStop(stop)
        if await outcome(of: stop) == .confirmed { store.removePendingStop(sessionId: stop.sessionId) }
    }

    private func outcome(of stop: PendingLiveShareStop) async -> LiveShareRecovery.StopOutcome {
        let first = LiveShareRecovery.outcome(statusCode: await send(stop, false), alreadyRefreshed: false)
        guard first == .refreshTokenAndRetry else { return first }
        return LiveShareRecovery.outcome(statusCode: await send(stop, true), alreadyRefreshed: true)
    }

    /// Sends every stored stop once, refreshing the token once on a rejection, after dropping any a
    /// day old. True when none is left.
    @discardableResult
    func sendAll() async -> Bool {
        let stops = LiveShareRecovery.pruned(store.loadPendingStops(), now: now())
        store.savePendingStops(stops)
        for stop in stops where await outcome(of: stop) == .confirmed {
            store.removePendingStop(sessionId: stop.sessionId)
        }
        return store.loadPendingStops().isEmpty
    }

    private func run() async {
        var attempt = 0
        while true {
            if await sendAll() { return }
            if needsAnotherRun {
                // Kicked while sending (a new stop, launch, the foreground): go again now.
                needsAnotherRun = false
                attempt = 0
                continue
            }
            await wait(Self.retryDelay(afterAttempt: attempt))
            attempt += 1
            if needsAnotherRun {
                // Kicked while waiting: the wait ended early and the next pass is now.
                needsAnotherRun = false
                attempt = 0
            }
        }
    }

    /// A wait that `kick()` can end early; a send already under way is never cut short.
    private func wait(_ seconds: TimeInterval) async {
        let sleeping = Task { await self.sleep(seconds) }
        waiting = sleeping
        await sleeping.value
        waiting = nil
    }
}
