import XCTest
@testable import track_me_ios

/// TASK-468 E1 (Product, 27 Dec 07:05): with the app's Live ride on and the relay's off, sharing
/// falls back to a plain live share, watch only, instead of "Couldn't start live ride".
@MainActor
final class LiveRideWatchOnlyFallbackTests: XCTestCase {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    // MARK: The relay's answer

    func testOnlyA409WithLiveRideDisabledMeansTheRelaysSwitchIsOff() {
        XCTAssertTrue(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"code":"LIVE_RIDE_DISABLED"}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"code":"TOKEN_IN_USE"}"#)),
                       "a collision gets fresh material instead")
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"error":"Maximum 5 Trusted Watchers reached."}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 400, data: data(#"{"code":"LIVE_RIDE_DISABLED"}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data("not json")))
    }

    // MARK: Retries

    func testACollisionOrALostReplyIsRetriedButTheSwitchBeingOffIsNot() {
        typealias Backend = PairedLiveRideBackend
        XCTAssertEqual(Backend.retry(after: .failure(.http(statusCode: 409, retryAfterSeconds: nil))), .freshMaterial)
        XCTAssertEqual(Backend.retry(after: .failure(.transport)), .sameMaterial)
        XCTAssertNil(Backend.retry(after: .failure(.liveRideDisabled)), "a retry can't turn the relay's switch on")
        XCTAssertNil(Backend.retry(after: .failure(.http(statusCode: 429, retryAfterSeconds: 60))))
        XCTAssertNil(Backend.retry(after: .failure(.signedOut)))
        XCTAssertNil(Backend.retry(after: .success("sess_1")))
    }

    // MARK: A start without a group

    func testAStartWithoutItsGroupIsAPlainShare() {
        let group = PairedLiveShareStart(sessionId: "sess_1", groupId: "grp_1", joinCode: "ABCD2345")
        XCTAssertEqual(PairedLiveRideBackend.pairedGroup(group, sessionId: "sess_1"), group)
        XCTAssertNil(PairedLiveRideBackend.pairedGroup(nil, sessionId: "sess_1"),
                     "a relay from before TASK-467 ignores liveRide and names no group")
        XCTAssertNil(PairedLiveRideBackend.pairedGroup(group, sessionId: "sess_2"), "another start's group")
    }

    func testAWatchOnlyStartHasNoGroupNoCodeAndALinkWithoutAToken() {
        let started = PairedLiveRideBackend.watchOnlyStarted(sessionId: "sess_1", expiresAtMillis: 2_000_000,
                                                             notifiedWatchersCount: 2, sharedWatcherNames: ["Sam"])
        XCTAssertNil(started.groupId)
        XCTAssertNil(started.joinCode)
        XCTAssertEqual(started.shareLink, LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: nil))
        XCTAssertFalse(started.shareLink.contains("#"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken(started.shareLink))
        XCTAssertEqual(started.expiresAtMillis, 2_000_000)
        XCTAssertEqual(started.notifiedWatchersCount, 2)
        XCTAssertEqual(started.sharedWatcherNames, ["Sam"])
    }

    func testOnlyASessionLinkWithATokenCarriesJoining() {
        XCTAssertTrue(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"))
        XCTAssertTrue(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1?invite=t"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/g/#AbCdEfGhIjKlMnOpQrStUv"), "a legacy invite")
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/"))
    }

    // MARK: What the host sees

    func testAWatchOnlyHostHasNoLetFriendsJoinSwitch() throws {
        var state = LiveRideState()
        state.status = .active
        state.role = .host
        state.sessionId = "sess_1"
        state.activity = .cycle
        state.shareLink = "https://trackme.shvms.in/live/sess_1"
        let watchOnly = LiveRideSharePresentation(state: state, activity: .cycle, isAuthenticated: true,
                                                  isRecordingActive: true, offersRideWithoutLive: false,
                                                  shareLiveEnabled: true, localeCode: "en")
        let board = try XCTUnwrap(watchOnly.board)
        XCTAssertFalse(board.showsLetJoin, "nobody can join a plain share, so there's nothing to turn on")
        XCTAssertEqual(board.linkText, "trackme.shvms.in/live/sess_1")

        state.groupId = "grp_1"
        state.shareLink = "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"
        let paired = LiveRideSharePresentation(state: state, activity: .cycle, isAuthenticated: true,
                                               isRecordingActive: true, offersRideWithoutLive: false,
                                               shareLiveEnabled: true, localeCode: "en")
        XCTAssertEqual(paired.board?.showsLetJoin, true)
    }

    func testAWatchOnlyHostStaysLiveOnTheLiveShareAlone() {
        var local = LiveRideState()
        local.status = .active
        local.role = .host
        local.sessionId = "sess_1"
        local.shareLink = "https://trackme.shvms.in/live/sess_1"
        local.expiresAtMillis = 2_000_000
        let merged = LiveRideMerge.merge(local: local,
                                         liveShare: LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 1),
                                         group: GroupSessionState(), endNotice: nil, now: 1_000_000)
        XCTAssertEqual(merged.status, .active, "no group to wait for")
        XCTAssertNil(merged.groupId)
        XCTAssertEqual(merged.watchersCount, 1)
    }
}
