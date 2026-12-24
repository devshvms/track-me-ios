import FirebaseAuth
import Foundation

enum LiveRideBackendError: Error, Equatable {
    /// The link has neither an invite token nor a join code.
    case nothingToJoinWith
    /// The group relay joined but reported no group.
    case missingGroup
}

/// A Live ride over the two relays that exist today (SCOPE_1.9.8 §14 "Recommended start"), until
/// TASK-467's backend lands. The twin of Android's `LegacyCoupledLiveRideBackend` (#88):
/// - **Start:** the live share first (public link, web viewer, trusted watchers notified as
///   today), then the group (end-to-end encrypted, app-only, up to 5 riders). The share link is
///   the live share's, with the group's invite token in its `#fragment`.
/// - **Without the group** (it couldn't be created) the live ride is watch-only, as on Android.
/// - **Join:** the group, by invite token or join code.
/// - **Stop:** the host ends both; a rider leaves the group.
///
/// **One difference from Android:** Android starts the group straight after creating it and
/// ignores the result. The relay always refuses that (`GROUP_OF_ONE`: a group of one never goes
/// live), and iOS's `canStartGroup` forbids it, so iOS doesn't ask. Nothing is lost: a preparing
/// group already accepts joins and shares positions (`GroupRideManager.updateLatestLocation` runs
/// while the group is active, and the relay's sync takes positions in any state but ended).
final class CoupledLiveRideBackend: LiveRideBackend {
    let tracksLocalRelays = true

    private let liveShare: LiveSharingManager
    private let groups: GroupRideManager

    init(liveShare: LiveSharingManager = .shared, groups: GroupRideManager = .shared) {
        self.liveShare = liveShare
        self.groups = groups
    }

    func startHostSession(_ request: LiveRideHostRequest) async throws -> LiveRideStarted {
        let minutes = min(max(request.durationMinutes, 1), LiveRideLimits.maxCoupledDurationMinutes)
        let sessionId = try await liveShare.startSessionAndWait(
            durationMinutes: minutes,
            stopOnRideEnd: true,
            watcherUids: request.watcherUids,
            isLiveSharePrimary: request.isLiveSharePrimary,
            sharedWatcherNames: request.sharedWatcherNames,
            notifyWatchersOnEnd: request.notifyWatchersOnEnd
        ).get()

        // The group's name is end-to-end encrypted with it; riders see it on the join screen.
        let host = Auth.auth().currentUser?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let groupName = host.isEmpty ? "TrackMe \(request.activity.wireValue)" : "\(host) · \(request.activity.wireValue)"
        try? await groups.createGroup(groupName: groupName, durationMinutes: minutes, maxMembers: 5)
        let group = groups.state.isActive ? groups.state : nil

        let fallbackExpiry = liveShare.expiresAt.map { Int64($0.timeIntervalSince1970 * 1000) }
            ?? Int64(Date().timeIntervalSince1970 * 1000) + Int64(minutes) * 60_000
        return LiveRideStarted(
            sessionId: sessionId,
            groupId: group?.groupId,
            shareLink: LiveRideLink.buildShareURL(sessionId: sessionId, inviteToken: group?.inviteToken),
            joinCode: group?.joinCode,
            expiresAtMillis: (group?.expiresAtMillis ?? 0) > 0 ? group!.expiresAtMillis : fallbackExpiry,
            notifiedWatchersCount: liveShare.notifiedWatchersCount,
            sharedWatcherNames: request.sharedWatcherNames
        )
    }

    func joinSession(_ invite: LiveRideDeepLink) async throws -> LiveRideJoined {
        if let token = invite.inviteToken, !token.isEmpty {
            try await groups.joinByToken(token)
        } else if let code = invite.joinCode, !code.isEmpty {
            try await groups.joinByCode(code, viaCode: false)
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
                try? await groups.endGroup()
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
