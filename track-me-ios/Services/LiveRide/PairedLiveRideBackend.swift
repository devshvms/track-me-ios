import FirebaseAuth
import Foundation

/// A Live ride on TASK-467's paired relay, the twin of Android's `PairedLiveRideBackend` (#90):
/// - **Start:** one `POST /api/track/start` with `liveRide`. The relay creates the live share and the
///   Live ride group together and binds them (`liveSessionId`), so the link `/live/<sessionId>#<token>`
///   always opens that session's group. The token stays on the phone: only its hash and sealed
///   envelopes are sent.
/// - **Join:** resolve the group, check that it belongs to the link's session, and send that session
///   id with the join. The relay refuses a paired join without it.
/// - **Stop:** the host stops the live share, which ends the group on the relay; a rider leaves.
/// - **No Live ride on the relay** (TASK-468 E1, Product 27 Dec 07:05): the host still gets a plain
///   live share, watch only (no group, a link without a token). A relay with its Live ride switch
///   off answers `409 LIVE_RIDE_DISABLED`, so the start is sent again without `liveRide`; a relay
///   from before TASK-467 ignores `liveRide` and makes a plain share, which is kept.
///
/// It replaces `CoupledLiveRideBackend` (a live share plus a separate, unbound group), whose groups
/// Android hosts and riders refuse: Android checks the session, and the relay wants it on the join.
final class PairedLiveRideBackend: LiveRideBackend {
    let tracksLocalRelays = true

    private let liveShare: LiveSharingManager
    private let groups: GroupRideManager

    init(liveShare: LiveSharingManager = .shared, groups: GroupRideManager = .shared) {
        self.liveShare = liveShare
        self.groups = groups
    }

    /// One start's material: the token and code stay here; `pair` is the request's `liveRide`.
    struct Attempt {
        let token: String
        let joinCode: String
        let pair: [String: Any]
    }

    static func buildAttempt(activity: LiveRideActivity, groupName: String, displayName: String?,
                             photoUrl: String?, uid: String) throws -> Attempt {
        let token = try GroupCrypto.generateInviteToken()
        let key = try GroupCrypto.deriveGroupKey(token: token)
        let joinCode = try GroupCrypto.generateJoinCode()
        let meta = try GroupCrypto.seal(
            key: key,
            plaintext: try GroupWire.encodeMeta(name: groupName, ownerDisplayName: displayName),
            purpose: .meta
        )
        let roster = try GroupCrypto.seal(
            key: key,
            plaintext: try GroupWire.encodeRoster(
                displayName: displayName,
                initials: GroupWire.initials(for: displayName),
                photoUrl: photoUrl
            ),
            purpose: .roster(uid: uid)
        )
        let pair = LiveSharingManager.buildLiveRidePair(
            activity: activity.wireValue,
            tokenHash: try GroupCrypto.groupTokenHash(token),
            joinCode: joinCode,
            wrappedToken: try GroupCrypto.wrapTokenForCode(joinCode: joinCode, token: token),
            meta: meta,
            roster: roster
        )
        return Attempt(token: token, joinCode: joinCode, pair: pair)
    }

    /// The group's name is end-to-end encrypted with it; riders see it on the join screen.
    static func groupName(host: String?, activity: LiveRideActivity) -> String {
        let host = host?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return host.isEmpty ? "TrackMe \(activity.wireValue)" : "\(host) · \(activity.wireValue)"
    }

    /// How a failed start is sent again.
    enum Retry: Equatable {
        /// A token or code collision (409): fresh material.
        case freshMaterial
        /// A lost reply: the same material, so the relay resumes the session it may already have made.
        case sameMaterial
    }

    /// As Android: once, for a collision or a lost reply. Not for `liveRideDisabled`, which a retry
    /// can't change.
    static func retry(after result: Result<String, LiveShareStartError>) -> Retry? {
        switch result {
        case .failure(.http(statusCode: 409, _)): return .freshMaterial
        case .failure(.transport): return .sameMaterial
        default: return nil
        }
    }

    /// The group a paired start made for `sessionId`; nil when the relay made a plain share.
    static func pairedGroup(_ last: PairedLiveShareStart?, sessionId: String) -> PairedLiveShareStart? {
        guard let last, last.sessionId == sessionId else { return nil }
        return last
    }

    /// A plain live share as a Live ride: watch only, so no group, no code and a link without a token.
    static func watchOnlyStarted(sessionId: String, expiresAtMillis: Int64, notifiedWatchersCount: Int,
                                 sharedWatcherNames: [String]) -> LiveRideStarted {
        LiveRideStarted(
            sessionId: sessionId,
            groupId: nil,
            shareLink: LiveRideLink.buildShareURL(sessionId: sessionId, inviteToken: nil),
            joinCode: nil,
            expiresAtMillis: expiresAtMillis,
            notifiedWatchersCount: notifiedWatchersCount,
            sharedWatcherNames: sharedWatcherNames
        )
    }

    func startHostSession(_ request: LiveRideHostRequest) async throws -> LiveRideStarted {
        guard let user = Auth.auth().currentUser else { throw LiveShareStartError.signedOut }
        let minutes = min(max(request.durationMinutes, 1), LiveRideLimits.maxCoupledDurationMinutes)
        let groupName = Self.groupName(host: user.displayName, activity: request.activity)
        let photoUrl = user.photoURL?.absoluteString
        func makeAttempt() throws -> Attempt {
            try Self.buildAttempt(activity: request.activity, groupName: groupName,
                                  displayName: user.displayName, photoUrl: photoUrl, uid: user.uid)
        }

        // One mark for every attempt below, so a retry can't start sharing after the ride has ended.
        let rideEndMark = liveShare.rideEndMark
        var attempt = try makeAttempt()
        var result = await start(request, minutes: minutes, attempt: attempt, rideEndMark: rideEndMark)
        switch Self.retry(after: result) {
        case .freshMaterial:
            attempt = try makeAttempt()
            result = await start(request, minutes: minutes, attempt: attempt, rideEndMark: rideEndMark)
        case .sameMaterial:
            result = await start(request, minutes: minutes, attempt: attempt, rideEndMark: rideEndMark)
        case nil:
            break
        }
        if result == .failure(.liveRideDisabled) {
            result = await start(request, minutes: minutes, attempt: nil, rideEndMark: rideEndMark)
        }

        let sessionId = try result.get()
        // The ride can end between the share's start and this line; a group made now would outlive it.
        guard liveShare.rideEndMark == rideEndMark else { throw LiveShareStartError.rideEnded }
        let expiresAtMillis = liveShare.expiresAt.map { Int64($0.timeIntervalSince1970 * 1000) }
            ?? Int64(Date().timeIntervalSince1970 * 1000) + Int64(minutes) * 60_000
        guard let paired = Self.pairedGroup(liveShare.lastPairedStart, sessionId: sessionId) else {
            return Self.watchOnlyStarted(sessionId: sessionId, expiresAtMillis: expiresAtMillis,
                                         notifiedWatchersCount: liveShare.notifiedWatchersCount,
                                         sharedWatcherNames: request.sharedWatcherNames)
        }
        let joinCode = paired.joinCode ?? attempt.joinCode
        try groups.adoptPairedGroup(
            groupId: paired.groupId,
            liveSessionId: sessionId,
            token: attempt.token,
            joinCode: joinCode,
            groupName: groupName,
            expiresAtMillis: expiresAtMillis
        )
        return LiveRideStarted(
            sessionId: sessionId,
            groupId: paired.groupId,
            shareLink: LiveRideLink.buildShareURL(sessionId: sessionId, inviteToken: attempt.token),
            joinCode: joinCode,
            expiresAtMillis: expiresAtMillis,
            notifiedWatchersCount: liveShare.notifiedWatchersCount,
            sharedWatcherNames: request.sharedWatcherNames
        )
    }

    /// One `POST /api/track/start`: paired with `attempt`'s material, plain without it.
    private func start(_ request: LiveRideHostRequest, minutes: Int, attempt: Attempt?,
                       rideEndMark: Int) async -> Result<String, LiveShareStartError> {
        await liveShare.startSessionAndWait(
            durationMinutes: minutes,
            stopOnRideEnd: true,
            watcherUids: request.watcherUids,
            isLiveSharePrimary: request.isLiveSharePrimary,
            sharedWatcherNames: request.sharedWatcherNames,
            notifyWatchersOnEnd: request.notifyWatchersOnEnd,
            liveRide: attempt?.pair,
            rideEndMark: rideEndMark
        )
    }

    func joinSession(_ invite: LiveRideDeepLink) async throws -> LiveRideJoined {
        if let token = invite.inviteToken, !token.isEmpty {
            try await groups.joinByToken(token, expectedLiveSessionId: invite.sessionId)
        } else if let code = invite.joinCode, !code.isEmpty {
            try await groups.joinByCode(code, viaCode: false, expectedLiveSessionId: invite.sessionId)
        } else {
            throw LiveRideBackendError.nothingToJoinWith
        }
        let group = groups.state
        guard let groupId = group.groupId else { throw LiveRideBackendError.missingGroup }
        let token = invite.inviteToken ?? group.inviteToken
        let shareLink: String
        if let sessionId = invite.sessionId, !sessionId.isEmpty {
            shareLink = LiveRideLink.buildShareURL(sessionId: sessionId, inviteToken: token)
        } else if let token, LiveRideLink.isValidToken(token) {
            shareLink = LiveRideLink.legacyGroupInviteURL(token: token)
        } else {
            shareLink = APIConfig.baseURL
        }
        return LiveRideJoined(sessionId: invite.sessionId, groupId: groupId, shareLink: shareLink,
                              joinCode: group.joinCode, expiresAtMillis: group.expiresAtMillis)
    }

    func stopHostSession(reason: String, stopKind: LiveShareStopKind) async {
        if liveShare.isActive {
            liveShare.stopSession(reason: reason, stopKind: stopKind)
        }
        if groups.state.isActive {
            if groups.state.isLeader {
                // Stopping the live share ended the group on the relay (`/api/track/<id>/stop`).
                groups.clearPairedSessionLocally()
            } else {
                await groups.leaveGroup()
            }
        }
    }

    func leaveJoinedSession() async {
        if groups.state.isActive {
            await groups.leaveGroup()
        }
    }
}
