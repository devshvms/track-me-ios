import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the `rx_live_ride` flag and where an opened link goes (SCOPE_1.9.8 §14).
@MainActor
final class LiveRideRoutingTests: XCTestCase {
    private let token = "AbCdEfGhIjKlMnOpQrStUv" // 22 base64url characters

    func testFlagIsFailClosed() {
        XCTAssertEqual(FeatureFlag.rxLiveRide.key, "rx_live_ride")
        XCTAssertFalse(FeatureFlag.rxLiveRide.bakedInDefault)
        XCTAssertEqual(FeatureFlagsManager.parsePayload(["rx_live_ride": "true"])[.rxLiveRide], false,
                       "only a real boolean turns it on")
        XCTAssertEqual(FeatureFlagsManager.parsePayload(["rx_live_ride": true])[.rxLiveRide], true)
    }

    func testTheSharedFlagCantTurnLiveRideOnBeforeIOSHasItsScreens() {
        XCTAssertFalse(LiveRideAvailability.iosScreensReady)
        XCTAssertFalse(LiveRideAvailability.isOn(flagOn: true), "Android QA turning the flag on changes nothing on iOS yet")
        XCTAssertTrue(LiveRideAvailability.isOn(flagOn: true, screensReady: true))
        XCTAssertFalse(LiveRideAvailability.isOn(flagOn: false, screensReady: true))
    }

    func testLiveRideOffLeavesEveryLinkToTodaysHandlers() throws {
        let group = try XCTUnwrap(URL(string: "https://trackme.shvms.in/g/#\(token)"))
        let live = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/sess_1234#\(token)"))
        XCTAssertNil(LiveRideRouting.invitation(for: group, liveRideOn: false))
        XCTAssertNil(LiveRideRouting.invitation(for: live, liveRideOn: false))
    }

    func testLiveRideOnOpensGroupAndLiveLinksAsAnInvitation() throws {
        let group = try XCTUnwrap(LiveRideRouting.invitation(
            for: XCTUnwrap(URL(string: LiveRideLink.legacyGroupInviteURL(token: token))), liveRideOn: true))
        XCTAssertEqual(group.inviteToken, token)
        XCTAssertTrue(group.isLegacyGroupLink)
        XCTAssertTrue(group.canJoin)

        let live = try XCTUnwrap(LiveRideRouting.invitation(
            for: XCTUnwrap(URL(string: LiveRideLink.buildShareURL(sessionId: "sess_1234", inviteToken: token))),
            liveRideOn: true))
        XCTAssertEqual(live.sessionId, "sess_1234")
        XCTAssertEqual(live.inviteToken, token)
        XCTAssertTrue(live.canWatch && live.canJoin)
    }

    func testWatcherAddLinksKeepTheirOwnFlow() throws {
        let watcher = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/watcher?code=abcdEFGH1234"))
        XCTAssertNotNil(TrustedWatchersManager.parseWatcherInviteLink(watcher))
        XCTAssertNil(LiveRideRouting.invitation(for: watcher, liveRideOn: true))
    }

    func testOtherLinksAreNotInvitations() throws {
        XCTAssertNil(LiveRideRouting.invitation(for: try XCTUnwrap(URL(string: "https://trackme.shvms.in/privacy")), liveRideOn: true))
    }
}
