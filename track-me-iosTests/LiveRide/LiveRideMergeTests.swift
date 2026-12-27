import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): how one Live ride session reads from the live share and the group relay
/// (SCOPE_1.9.8 §14). The rules are Android's `LiveRideManager.mergeState` and
/// `resolveRelayLeaveReason` (#88), including the fixes from its review: a session the relays
/// ended goes idle and reports one leave.
@MainActor
final class LiveRideMergeTests: XCTestCase {
    private let now: Int64 = 1_000_000
    private let token = "AbCdEfGhIjKlMnOpQrStUv"

    private func group(_ status: GroupSessionStatus, riders: Int = 1, leader: Bool = true, expiresAt: Int64 = 2_000_000) -> GroupSessionState {
        var g = GroupSessionState()
        g.status = status
        g.groupId = "grp_1"
        g.inviteToken = token
        g.joinCode = "ABCD2345"
        g.isLeader = leader
        g.expiresAtMillis = expiresAt
        g.roster = (0..<riders).map { GroupWire.RosterEntry(uid: "u\($0)", displayName: nil, initials: nil, photoUrl: nil) }
        return g
    }

    private func host(expiresAt: Int64 = 2_000_000) -> LiveRideState {
        LiveRideState(status: .active, role: .host, sessionId: "sess_1", groupId: "grp_1", activity: .walk,
                      shareLink: "https://trackme.shvms.in/live/sess_1#\(token)", ridersCount: 1, watchersCount: 0,
                      expiresAtMillis: expiresAt)
    }

    private func joined(expiresAt: Int64 = 2_000_000) -> LiveRideState {
        LiveRideState(status: .active, role: .joinedRider, sessionId: "sess_1", groupId: "grp_1", activity: .run,
                      ridersCount: 2, expiresAtMillis: expiresAt)
    }

    private let sharing = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 4)

    private func merge(_ local: LiveRideState, _ share: LiveShareSnapshot, _ g: GroupSessionState,
                       _ notice: GroupEndNotice? = nil, tracks: Bool = true) -> LiveRideState {
        LiveRideMerge.merge(local: local, liveShare: share, group: g, endNotice: notice, now: now, tracksLocalRelays: tracks)
    }

    // MARK: Host

    func testHostCountsRidersFromTheRosterAndWatchersFromTheLiveShare() {
        let merged = merge(host(), sharing, group(.live, riders: 3, expiresAt: 1_900_000))
        XCTAssertEqual(merged.status, .active)
        XCTAssertEqual(merged.ridersCount, 3)
        XCTAssertEqual(merged.watchersCount, 4)
        XCTAssertEqual(merged.expiresAtMillis, 1_900_000, "the group's expiry wins")
        XCTAssertEqual(merged.activity, .walk)
    }

    func testHostStaysActiveOnTheLiveShareAloneWithoutCountingAGroup() {
        var local = host()
        local.ridersCount = nil
        let merged = merge(local, sharing, GroupSessionState())
        XCTAssertEqual(merged.status, .active)
        XCTAssertEqual(merged.ridersCount, 1, "the host rides")
        XCTAssertEqual(merged.watchersCount, 4)
    }

    func testHostEndsWhenEitherRelayExpires() {
        let expiredShare = LiveShareSnapshot(isActive: false, isExpired: true, sessionId: "sess_1")
        XCTAssertEqual(merge(host(), expiredShare, group(.live)).status, .idle, "even with the group still live")
        XCTAssertEqual(merge(host(), LiveShareSnapshot(), group(.ended), GroupEndNotice(reason: .expired, rideStillRecording: true)).status, .idle)
        XCTAssertEqual(merge(host(expiresAt: now - 1), sharing, group(.live)).status, .idle, "its own expiry passed")
    }

    func testHostEndsWhenBothRelaysStop() {
        XCTAssertEqual(merge(host(), LiveShareSnapshot(), group(.ended)), LiveRideState())
    }

    // MARK: Joined rider

    func testJoinedRiderFollowsTheGroup() {
        let merged = merge(joined(), LiveShareSnapshot(), group(.live, riders: 4, leader: false))
        XCTAssertEqual(merged.status, .active)
        XCTAssertEqual(merged.ridersCount, 4)
        XCTAssertNil(merged.watchersCount, "a rider's phone doesn't know the watchers")
        XCTAssertEqual(merge(joined(), LiveShareSnapshot(), group(.ended, leader: false)).status, .idle, "the host ended it")
        XCTAssertEqual(merge(joined(expiresAt: now), LiveShareSnapshot(), group(.live, leader: false)).status, .idle)
    }

    // MARK: Other states

    func testStartingIsShownAsItIsWhateverTheRelaysSay() {
        let starting = LiveRideState(status: .starting, role: .host, activity: .car)
        XCTAssertEqual(merge(starting, LiveShareSnapshot(isExpired: true), group(.ended)), starting)
    }

    func testABackendThatDoesntDriveTheRelaysKeepsItsSession() {
        XCTAssertEqual(merge(host(), LiveShareSnapshot(), GroupSessionState(), tracks: false), host())
        XCTAssertFalse(LiveRideMerge.relaysEnded(local: host(), merged: host(), tracksLocalRelays: false))
    }

    func testAGroupStillLiveAfterARelaunchBecomesTheSessionAgain() {
        let asHost = merge(LiveRideState(), sharing, group(.live, riders: 2, leader: true))
        XCTAssertEqual(asHost.status, .active)
        XCTAssertEqual(asHost.role, .host)
        XCTAssertEqual(asHost.shareLink, "https://trackme.shvms.in/live/sess_1#\(token)")
        XCTAssertEqual(asHost.ridersCount, 2)
        XCTAssertEqual(asHost.watchersCount, 4)
        XCTAssertEqual(asHost.joinCode, "ABCD2345")

        let asRider = merge(LiveRideState(), LiveShareSnapshot(), group(.live, leader: false))
        XCTAssertEqual(asRider.role, .joinedRider)
        XCTAssertEqual(asRider.shareLink, "https://trackme.shvms.in/g/#\(token)", "no live share: the old group link")
        XCTAssertNil(asRider.watchersCount)
        XCTAssertEqual(LiveRideLink.parse(urlString: asRider.shareLink)?.inviteToken, token, "and it still opens Join")

        XCTAssertEqual(merge(LiveRideState(), LiveShareSnapshot(), group(.live, expiresAt: now)), LiveRideState(), "expired group")
        XCTAssertEqual(merge(LiveRideState(), LiveShareSnapshot(), GroupSessionState()), LiveRideState())
    }

    func testAWatchOnlyShareStillRunningAfterARelaunchIsShownWithItsLinkAndStop() {
        let share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 3, expiresAtMillis: 1_900_000,
                                      notifiedWatchersCount: 2, sharedWatcherNames: ["Asha"])
        let restored = merge(LiveRideState(), share, GroupSessionState())
        XCTAssertEqual(restored.status, .active, "a phone sending its position always shows it (Product 08:06)")
        XCTAssertEqual(restored.role, .host, "so Stop stops the share")
        XCTAssertEqual(restored.sessionId, "sess_1")
        XCTAssertNil(restored.groupId)
        XCTAssertNil(restored.joinCode)
        XCTAssertEqual(restored.shareLink, "https://trackme.shvms.in/live/sess_1", "watch only: no token")
        XCTAssertEqual(restored.ridersCount, 1)
        XCTAssertEqual(restored.watchersCount, 3)
        XCTAssertEqual(restored.expiresAtMillis, 1_900_000)
        XCTAssertEqual(restored.notifiedWatchersCount, 2, "Notify trusted watchers stays as it was")
        XCTAssertEqual(restored.sharedWatcherNames, ["Asha"])

        XCTAssertEqual(merge(LiveRideState(), LiveShareSnapshot(isActive: false, isExpired: true), GroupSessionState()),
                       LiveRideState(), "an expired share shows nothing")
        XCTAssertEqual(merge(LiveRideState(), LiveShareSnapshot(), GroupSessionState()), LiveRideState(), "nor a stopped one")
    }

    func testARestoredPairedRideKeepsItsJoinLinkAndTrustedWatcherCount() {
        var share = sharing
        share.notifiedWatchersCount = 2
        let restored = merge(LiveRideState(), share, group(.live, riders: 2, leader: true))
        XCTAssertEqual(restored.shareLink, "https://trackme.shvms.in/live/sess_1#\(token)", "the group's join link wins")
        XCTAssertEqual(restored.groupId, "grp_1")
        XCTAssertEqual(restored.notifiedWatchersCount, 2)
    }

    // MARK: Leaving

    func testRelaysEndingAnActiveSessionIsReportedOnce() {
        let ended = merge(host(), LiveShareSnapshot(), group(.ended))
        XCTAssertTrue(LiveRideMerge.relaysEnded(local: host(), merged: ended))
        XCTAssertFalse(LiveRideMerge.relaysEnded(local: LiveRideState(), merged: ended), "after the reset, nothing more")
        XCTAssertFalse(LiveRideMerge.relaysEnded(local: host(), merged: merge(host(), sharing, group(.live))))
    }

    func testLeaveReasonSaysWhyTheRelaysEndedIt() {
        func reason(_ local: LiveRideState, _ share: LiveShareSnapshot = LiveShareSnapshot(), _ notice: GroupEndNotice? = nil) -> LiveRideLeaveReason {
            LiveRideMerge.leaveReason(local: local, liveShare: share, endNotice: notice, now: now)
        }
        XCTAssertEqual(reason(host(), LiveShareSnapshot(isExpired: true)), .expired)
        XCTAssertEqual(reason(joined(), LiveShareSnapshot(), GroupEndNotice(reason: .expired, rideStillRecording: true)), .expired)
        XCTAssertEqual(reason(joined(expiresAt: now)), .expired)
        XCTAssertEqual(reason(joined(), LiveShareSnapshot(), GroupEndNotice(reason: .removed, rideStillRecording: true)), .removed)
        XCTAssertEqual(reason(joined(), LiveShareSnapshot(), GroupEndNotice(reason: .ended, rideStillRecording: true)), .hostEnded)
        XCTAssertEqual(reason(joined()), .hostEnded)
    }
}
