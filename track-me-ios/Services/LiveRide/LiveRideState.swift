import Foundation

// TASK-468 (SCOPE_1.9.8 §14): one Live ride session over the two relays that exist today, the
// live share (public link, web viewer, watching the host) and the group relay (end-to-end
// encrypted, app-only, up to 5 riders). The twin of Android's `LiveRideState` and
// `LiveRideManager.mergeState` (#88).

nonisolated enum LiveRideStatus: Equatable, Sendable { case idle, starting, active, error }

nonisolated enum LiveRideRole: Equatable, Sendable { case none, host, joinedRider }

nonisolated struct LiveRideState: Equatable, Sendable {
    var status: LiveRideStatus = .idle
    var role: LiveRideRole = .none
    var sessionId: String?
    var groupId: String?
    var activity: LiveRideActivity = .cycle
    var shareLink: String?
    var joinCode: String?
    var ridersCount: Int?
    var watchersCount: Int?
    var expiresAtMillis: Int64 = 0
    var notifiedWatchersCount = 0
    var sharedWatcherNames: [String] = []

    var isActive: Bool { status == .active }
}

/// What the merge needs from the live share. `isExpired` is true once the share stopped because
/// its time ran out (`LiveShareStopKind.expired`), which Android reads from its status.
nonisolated struct LiveShareSnapshot: Equatable, Sendable {
    var isActive = false
    var isExpired = false
    var sessionId: String?
    var activeViewers = 0
    var expiresAtMillis: Int64 = 0
    var notifiedWatchersCount = 0
    var sharedWatcherNames: [String] = []
    /// "Let friends join" as kept with the share, read when a relaunch restores the host.
    var allowsJoining = true
}

enum LiveRideMerge {
    /// What the app shows, from what this phone started or joined (`local`) and what the two
    /// relays say now:
    /// - **Host:** active while the live share or the group is, until either expires. Riders come
    ///   from the group roster, watchers from the live share.
    /// - **Joined rider:** active while the group is, until it expires.
    /// - **Restored:** a group still active with nothing local (the app was relaunched) becomes
    ///   the session again, as host if this phone leads it. A live share running with no group
    ///   (watch only) becomes a watch-only session, so it is never sent out of sight (Product 08:06).
    /// - When the relays end an active session, it becomes idle (with `tracksLocalRelays`).
    static func merge(local: LiveRideState, liveShare: LiveShareSnapshot, group: GroupSessionState,
                      endNotice: GroupEndNotice?, now: Int64, tracksLocalRelays: Bool = true) -> LiveRideState {
        if local.status == .starting { return local }
        let expiredLocally = local.expiresAtMillis > 0 && local.expiresAtMillis <= now
        let hostExpired = local.role == .host && (
            liveShare.isExpired
                || (local.groupId != nil && group.status == .ended && endNotice?.reason == .expired)
                || expiredLocally)
        let activeHost = local.role == .host && !hostExpired && (liveShare.isActive || group.isActive)
        let activeJoin = local.role == .joinedRider && !expiredLocally && group.isActive

        if activeHost {
            var next = local
            next.status = .active
            next.groupId = group.groupId ?? local.groupId
            next.ridersCount = group.isActive ? max(1, group.roster.count) : (local.ridersCount ?? 1)
            next.watchersCount = liveShare.isActive ? liveShare.activeViewers : local.watchersCount
            next.expiresAtMillis = group.expiresAtMillis > 0 ? group.expiresAtMillis : local.expiresAtMillis
            return next
        }
        if activeJoin {
            var next = local
            next.status = .active
            next.groupId = group.groupId ?? local.groupId
            next.ridersCount = max(1, group.roster.count)
            next.expiresAtMillis = group.expiresAtMillis > 0 ? group.expiresAtMillis : local.expiresAtMillis
            return next
        }
        if local.role != .none && local.status == .active {
            // The relays ended, expired or removed this session; a backend that doesn't drive
            // the relays keeps what it set.
            return tracksLocalRelays ? LiveRideState() : local
        }
        let groupExpired = group.expiresAtMillis > 0 && group.expiresAtMillis <= now
        if group.isActive && !liveShare.isExpired && !groupExpired {
            let token = group.inviteToken
            return LiveRideState(
                status: .active,
                role: group.isLeader ? .host : .joinedRider,
                sessionId: liveShare.sessionId,
                groupId: group.groupId,
                activity: local.activity,
                shareLink: liveShare.sessionId.map { LiveRideLink.buildShareURL(sessionId: $0, inviteToken: token) }
                    ?? token.map { LiveRideLink.legacyGroupInviteURL(token: $0) },
                joinCode: group.joinCode,
                ridersCount: max(1, group.roster.count),
                watchersCount: liveShare.isActive ? liveShare.activeViewers : nil,
                expiresAtMillis: group.expiresAtMillis,
                notifiedWatchersCount: liveShare.isActive ? liveShare.notifiedWatchersCount : 0,
                sharedWatcherNames: liveShare.isActive ? liveShare.sharedWatcherNames : [])
        }
        if liveShare.isActive, !liveShare.isExpired, let sessionId = liveShare.sessionId {
            return LiveRideState(
                status: .active,
                role: .host,
                sessionId: sessionId,
                activity: local.activity,
                shareLink: LiveRideLink.buildShareURL(sessionId: sessionId, inviteToken: nil),
                ridersCount: 1,
                watchersCount: liveShare.activeViewers,
                expiresAtMillis: liveShare.expiresAtMillis,
                notifiedWatchersCount: liveShare.notifiedWatchersCount,
                sharedWatcherNames: liveShare.sharedWatcherNames)
        }
        return local
    }

    /// True when the relays just ended an active session this phone started or joined: the
    /// manager then resets it and sends `live_ride_left` once, with `leaveReason`.
    static func relaysEnded(local: LiveRideState, merged: LiveRideState, tracksLocalRelays: Bool = true) -> Bool {
        tracksLocalRelays && local.role != .none && local.status == .active && merged.status == .idle
    }

    /// Why the relays ended it: time ran out, the rider was removed, or the host ended it.
    static func leaveReason(local: LiveRideState, liveShare: LiveShareSnapshot, endNotice: GroupEndNotice?,
                            now: Int64) -> LiveRideLeaveReason {
        if endNotice?.reason == .expired || liveShare.isExpired { return .expired }
        if local.expiresAtMillis > 0 && local.expiresAtMillis <= now { return .expired }
        if endNotice?.reason == .removed { return .removed }
        return .hostEnded
    }
}
