import Foundation
import Observation

/// What a Live ride backend starts and joins with (TASK-468, SCOPE_1.9.8 §14). Until TASK-467's
/// backend lands, `CoupledLiveRideBackend` couples the live share and the group relay that exist
/// today, as Android's `LegacyCoupledLiveRideBackend` (#88) does.
protocol LiveRideBackend: AnyObject {
    /// True when the backend drives the live share and group relays, so the manager ends the
    /// session when they stop or expire. Such a backend returns from a start or a join only once
    /// its relays report the session (the live share active, the group preparing or live), as
    /// `LiveSharingManager.startSessionAndWait` and `GroupRideManager.createGroup` / `joinByToken`
    /// do; otherwise the manager would read the new session as already ended.
    var tracksLocalRelays: Bool { get }

    func startHostSession(_ request: LiveRideHostRequest) async throws -> LiveRideStarted
    func joinSession(_ invite: LiveRideDeepLink) async throws -> LiveRideJoined
    func stopHostSession(reason: String, stopKind: LiveShareStopKind) async
    func leaveJoinedSession() async
}

nonisolated struct LiveRideHostRequest: Equatable, Sendable {
    var activity: LiveRideActivity
    var durationMinutes: Int
    var watcherUids: [String] = []
    var sharedWatcherNames: [String] = []
    var notifyWatchersOnEnd = true
    var isLiveSharePrimary = false
}

nonisolated struct LiveRideStarted: Equatable, Sendable {
    var sessionId: String
    var groupId: String?
    var shareLink: String
    var joinCode: String?
    var expiresAtMillis: Int64
    var notifiedWatchersCount = 0
    var sharedWatcherNames: [String] = []
}

nonisolated struct LiveRideJoined: Equatable, Sendable {
    var sessionId: String?
    var groupId: String
    var shareLink: String
    var joinCode: String?
    var expiresAtMillis: Int64
}

/// One Live ride: start as host, join from a link, stop or leave. `state` is what the app shows,
/// merged from what this phone started and what the relays say (`LiveRideMerge`). The twin of
/// Android's `LiveRideManager` (#88).
///
/// `startObservingRelays()` re-reads the relays whenever they change; `relaysChanged()` does it
/// once. `LiveRideManager.paired()` is the app's manager over its own relays.
@Observable
final class LiveRideManager {
    private(set) var state = LiveRideState()

    /// TASK-468 "Let friends join" (Product, 26 Dec 07:08): client-only, on for each new ride. Off
    /// hands out the link without its join token, so people who open it from then on can only watch.
    /// Anyone who already joined stays; no contract change. As on Android, the sheet shows it before
    /// the start too (Product, 26 Dec 23:50): that choice carries into the ride, and it turns back
    /// on when the ride ends. It is kept with the live share (`onAllowsJoiningChanged`), and a
    /// host session restored after a kill takes it back from there, so an opt-out survives.
    var allowsJoining = true {
        didSet { if oldValue != allowsJoining { onAllowsJoiningChanged?(allowsJoining) } }
    }
    @ObservationIgnored var onAllowsJoiningChanged: ((Bool) -> Void)?

    /// The link to hand out now: the join link, or its watch-only form while joining is off.
    var linkToShare: String? { linkToShare(for: state) }

    /// The same rule for `state`, such as the one a start just returned: the switch turned off
    /// before the start decides the first link copied and shared too.
    func linkToShare(for state: LiveRideState) -> String? {
        guard let link = state.shareLink?.trimmingCharacters(in: .whitespacesAndNewlines), !link.isEmpty else { return nil }
        return allowsJoining ? link : (LiveRideLink.watchOnlyURL(from: link) ?? link)
    }

    @ObservationIgnored private var local = LiveRideState()
    @ObservationIgnored private let backend: LiveRideBackend
    @ObservationIgnored private let relays: () -> (LiveShareSnapshot, GroupSessionState, GroupEndNotice?)
    @ObservationIgnored private let nowMillis: () -> Int64
    @ObservationIgnored private let report: (LiveRideTelemetryEvent) -> Void

    init(backend: LiveRideBackend,
         relays: @escaping () -> (LiveShareSnapshot, GroupSessionState, GroupEndNotice?),
         nowMillis: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
         report: @escaping (LiveRideTelemetryEvent) -> Void = { TelemetryManager.shared.trackLiveRide($0) }) {
        self.backend = backend
        self.relays = relays
        self.nowMillis = nowMillis
        self.report = report
        relaysChanged()
    }

    /// Re-reads the relays. When they ended the session this phone started or joined, it resets
    /// and reports `live_ride_left` once, with why.
    func relaysChanged() {
        let (share, group, notice) = relays()
        let merged = LiveRideMerge.merge(local: local, liveShare: share, group: group, endNotice: notice,
                                         now: nowMillis(), tracksLocalRelays: backend.tracksLocalRelays)
        if LiveRideMerge.relaysEnded(local: local, merged: merged, tracksLocalRelays: backend.tracksLocalRelays) {
            let ended = local
            local = LiveRideState()
            allowsJoining = true
            let reason = LiveRideMerge.leaveReason(local: ended, liveShare: share, endNotice: notice, now: nowMillis())
            report(LiveRideTelemetry.left(reason: reason, counts: LiveRideCounts(riders: ended.ridersCount, watchers: ended.watchersCount)))
        } else if local.role == .none, state.isActive, merged.status == .idle {
            // A session restored after a relaunch has no local copy, so it never reads as ended
            // above when its ride stops, its time runs out or the host ends it. Its "Let friends
            // join" ends with it all the same: the next ride starts with joining on.
            allowsJoining = true
        }
        if local.role == .none, merged.isActive, merged.role == .host, !state.isActive {
            // Restored after a relaunch: the host's own choice, not the default.
            allowsJoining = share.allowsJoining
        }
        if state != merged { state = merged }
    }

    /// Starts a live ride as its host. Returns the started state, so the share sheet uses the
    /// link it got rather than whatever `state` last said.
    @discardableResult
    func startAsHost(_ request: LiveRideHostRequest, source: LiveRideStartSource) async -> Result<LiveRideState, Error> {
        setLocal(LiveRideState(status: .starting, role: .host, activity: request.activity))
        do {
            let started = try await backend.startHostSession(request)
            let active = LiveRideState(status: .active, role: .host, sessionId: started.sessionId, groupId: started.groupId,
                                       activity: request.activity, shareLink: started.shareLink, joinCode: started.joinCode,
                                       ridersCount: 1, watchersCount: 0, expiresAtMillis: started.expiresAtMillis,
                                       notifiedWatchersCount: started.notifiedWatchersCount,
                                       sharedWatcherNames: started.sharedWatcherNames)
            setLocal(active)
            report(LiveRideTelemetry.started(source: source))
            return .success(active)
        } catch LiveShareStartError.rideEnded {
            // The rider ended the ride before it was shared: that is not an error to show.
            setLocal(LiveRideState())
            return .failure(LiveShareStartError.rideEnded)
        } catch {
            setLocal(LiveRideState(status: .error))
            return .failure(error)
        }
    }

    /// Joins the live ride a link points to; the rider's own recording is started by the caller.
    @discardableResult
    func join(_ invite: LiveRideDeepLink, activity: LiveRideActivity, watchersCount: Int? = nil) async -> Result<LiveRideState, Error> {
        setLocal(LiveRideState(status: .starting, role: .joinedRider, activity: activity))
        do {
            let joined = try await backend.joinSession(invite)
            let riders = max(1, relays().1.roster.count)
            let active = LiveRideState(status: .active, role: .joinedRider, sessionId: joined.sessionId, groupId: joined.groupId,
                                       activity: activity, shareLink: joined.shareLink, joinCode: joined.joinCode,
                                       ridersCount: riders, watchersCount: watchersCount, expiresAtMillis: joined.expiresAtMillis)
            setLocal(active)
            report(LiveRideTelemetry.joined(activity: activity, counts: LiveRideCounts(riders: riders, watchers: watchersCount)))
            return .success(active)
        } catch {
            setLocal(LiveRideState(status: .error))
            return .failure(error)
        }
    }

    /// The host stopping ends the live ride; a rider stopping leaves it (§14). The local state is
    /// cleared first, so the relays winding down don't report a second leave.
    func stopOrLeave(reason: LiveRideLeaveReason = .riderStopped, stopKind: LiveShareStopKind = .riderConfirmed) async {
        let current = state
        guard current.isActive || current.role != .none else { return }
        setLocal(LiveRideState())
        allowsJoining = true
        switch current.role {
        case .host: await backend.stopHostSession(reason: "Live ride stopped (\(reason.rawValue))", stopKind: stopKind)
        case .joinedRider: await backend.leaveJoinedSession()
        case .none: break
        }
        report(LiveRideTelemetry.left(reason: reason, counts: LiveRideCounts(riders: current.ridersCount, watchers: current.watchersCount)))
    }

    /// Re-reads the relays every time something `relays` reads changes. The relays are
    /// `@Observable`, so this follows them without polling.
    func startObservingRelays() {
        withObservationTracking {
            _ = relays()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.relaysChanged()
                self?.startObservingRelays()
            }
        }
    }

    /// The app's one Live ride, built on first use (a join or a share), over the app's relays.
    static let shared = LiveRideManager.paired()

    /// The app's Live ride over its own live share and group relays, paired on the relay
    /// (TASK-467), as Android's.
    static func paired(liveShare: LiveSharingManager = .shared, groups: GroupRideManager = .shared) -> LiveRideManager {
        let manager = LiveRideManager(
            backend: PairedLiveRideBackend(liveShare: liveShare, groups: groups),
            relays: { (liveShare.liveRideSnapshot, groups.state, groups.endNotice) })
        manager.onAllowsJoiningChanged = { liveShare.allowsJoining = $0 }
        manager.startObservingRelays()
        return manager
    }

    private func setLocal(_ next: LiveRideState) {
        local = next
        relaysChanged()
    }
}
