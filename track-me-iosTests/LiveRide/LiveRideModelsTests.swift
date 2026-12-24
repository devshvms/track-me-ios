import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): Live ride's model and link (SCOPE_1.9.8 §14). Cases follow Android's
/// `LiveRideModelsTest` and `LiveRideLinkTest` (#88), so both phones read a session and a link
/// the same way.
@MainActor
final class LiveRideModelsTests: XCTestCase {
    private let token = "AbCdEfGhIjKlMnOpQrStUv"

    // MARK: Activity

    func testWordingFollowsTheHostsActivity() {
        XCTAssertEqual(LiveRideActivity.walk.wordingFamily, .walk)
        XCTAssertEqual(LiveRideActivity.run.wordingFamily, .run)
        XCTAssertEqual(LiveRideActivity.cycle.wordingFamily, .ride)
        XCTAssertEqual(LiveRideActivity.bike.wordingFamily, .ride)
        XCTAssertEqual(LiveRideActivity.car.wordingFamily, .drive)
    }

    func testActivityRoundTripsThroughPersonaAndWire() {
        for activity in LiveRideActivity.allCases {
            XCTAssertEqual(LiveRideActivity(persona: activity.persona), activity)
            XCTAssertEqual(LiveRideActivity(wire: activity.wireValue), activity)
        }
        XCTAssertEqual(LiveRideActivity(persona: .auto), .cycle)
        XCTAssertEqual(LiveRideActivity(wire: " WALK "), .walk)
        XCTAssertEqual(LiveRideActivity(wire: "cycling"), .cycle)
        XCTAssertEqual(LiveRideActivity(wire: "motorbike"), .bike)
        XCTAssertEqual(LiveRideActivity(wire: "car_drive"), .car)
        XCTAssertEqual(LiveRideActivity(wire: "hovercraft"), .cycle, "unknown reads as a cycle")
        XCTAssertEqual(LiveRideActivity(wire: nil), .cycle)
    }

    func testCountsAreBucketedAndUnknownStaysUnknown() {
        XCTAssertEqual([nil, -1, 0, 1, 2, 3, 4, 5, 6, 40].map(LiveRideLimits.countBucket),
                       ["unknown", "unknown", "0", "1", "2_3", "2_3", "4_5", "4_5", "6_plus", "6_plus"])
    }

    func testTelemetryValuesMatchAndroid() {
        XCTAssertEqual(LiveRideStartSource.startSheet.rawValue, "start_sheet")
        XCTAssertEqual(LiveRideStartSource.homeCard.rawValue, "home_card")
        XCTAssertEqual(LiveRideLinkShareTarget.trustedWatchers.rawValue, "trusted_watchers")
        XCTAssertEqual(LiveRideLeaveReason.riderStopped.rawValue, "rider_stopped")
        XCTAssertEqual(LiveRideLeaveReason.hostEnded.rawValue, "host_ended")
        XCTAssertEqual(LiveRideOpenPlatform.web.rawValue, "web")
    }

    func testLiveRideEventsMatchAndroidAndCarryNoLocations() {
        XCTAssertEqual(LiveRideTelemetry.started(source: .rideScreen),
                       LiveRideTelemetryEvent(name: "live_ride_started", properties: ["platform": "ios", "source": "ride_screen"]))
        XCTAssertEqual(LiveRideTelemetry.linkShared(target: .copy, counts: LiveRideCounts(riders: 2, watchers: nil)).properties,
                       ["platform": "ios", "target": "copy", "riders_bucket": "2_3", "watchers_bucket": "unknown"])
        XCTAssertEqual(LiveRideTelemetry.opened(platform: .app, hasInvite: true).properties,
                       ["platform": "app", "has_invite": true])
        XCTAssertEqual(LiveRideTelemetry.joined(activity: .walk, counts: LiveRideCounts(riders: 5, watchers: 7)).properties,
                       ["platform": "ios", "activity": "walk", "riders_bucket": "4_5", "watchers_bucket": "6_plus"])
        XCTAssertEqual(LiveRideTelemetry.left(reason: .hostEnded).properties,
                       ["platform": "ios", "reason": "host_ended", "riders_bucket": "unknown", "watchers_bucket": "unknown"])

        let allowed: Set<String> = ["platform", "source", "target", "has_invite", "activity", "reason", "riders_bucket", "watchers_bucket"]
        for event in [LiveRideTelemetry.started(source: .homeCard), LiveRideTelemetry.linkShared(target: .systemSheet),
                      LiveRideTelemetry.opened(hasInvite: false), LiveRideTelemetry.joined(activity: .car),
                      LiveRideTelemetry.left(reason: .riderStopped)] {
            XCTAssertTrue(Set(event.properties.keys).isSubset(of: allowed), "\(event.name): enums and buckets only")
        }
    }

    // MARK: Link

    func testCoupledLinkCarriesTheTokenInTheFragment() throws {
        let link = try XCTUnwrap(LiveRideLink.parse(urlString: "https://trackme.shvms.in/live/sess_1234#\(token)"))
        XCTAssertEqual(link, LiveRideDeepLink(sessionId: "sess_1234", inviteToken: token, joinCode: nil, isLegacyGroupLink: false))
        XCTAssertTrue(link.canWatch)
        XCTAssertTrue(link.canJoin)
    }

    func testMalformedFragmentKeepsWatchAndDropsJoin() throws {
        let link = try XCTUnwrap(LiveRideLink.parse(urlString: "https://trackme.shvms.in/live/sess_1234#bad_token"))
        XCTAssertEqual(link.sessionId, "sess_1234")
        XCTAssertNil(link.inviteToken)
        XCTAssertTrue(link.canWatch)
        XCTAssertFalse(link.canJoin)
    }

    func testCustomSchemeLinkTakesTheTokenFromAnExtra() throws {
        let link = try XCTUnwrap(LiveRideLink.parse(urlString: "trackme://live/sess_5678", extraToken: token))
        XCTAssertEqual(link.sessionId, "sess_5678")
        XCTAssertEqual(link.inviteToken, token)
        XCTAssertTrue(link.canJoin)
    }

    func testOldGroupInvitesStillJoin() throws {
        let web = try XCTUnwrap(LiveRideLink.parse(urlString: "https://trackme.shvms.in/g#\(token)"))
        XCTAssertEqual(web, LiveRideDeepLink(sessionId: nil, inviteToken: token, joinCode: nil, isLegacyGroupLink: true))
        XCTAssertFalse(web.canWatch)
        XCTAssertTrue(web.canJoin)

        let app = try XCTUnwrap(LiveRideLink.parse(urlString: "trackme://group?t=\(token)"))
        XCTAssertTrue(app.isLegacyGroupLink)
        XCTAssertEqual(app.inviteToken, token)
        XCTAssertNil(LiveRideLink.parse(urlString: "https://trackme.shvms.in/g#short"), "nothing to join with")
    }

    func testTrustedWatcherPushIsWatchOnly() throws {
        let link = try XCTUnwrap(LiveRideLink.parse(urlString: nil, extraSessionId: "push_sess_99", extraType: "live_share_started"))
        XCTAssertEqual(link.sessionId, "push_sess_99")
        XCTAssertNil(link.inviteToken)
        XCTAssertTrue(link.canWatch)
        XCTAssertFalse(link.canJoin)
    }

    func testShareURLPutsAValidTokenOnlyInTheFragment() {
        XCTAssertEqual(LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: token), "https://trackme.shvms.in/live/sess_1#\(token)")
        XCTAssertEqual(LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: "invalid"), "https://trackme.shvms.in/live/sess_1")
        XCTAssertEqual(LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: nil, baseURL: "https://example.test/"),
                       "https://example.test/live/sess_1")
        let built = LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: token)
        let components = URLComponents(string: built)
        XCTAssertFalse((components?.path ?? "").contains(token), "never in the path")
        XCTAssertNil(components?.query, "never in the query")
        XCTAssertEqual(LiveRideLink.parse(urlString: built)?.inviteToken, token, "the app reads back what it shares")
    }

    func testTokenRulesMatchTheGroupRelay() throws {
        XCTAssertTrue(LiveRideLink.isValidToken(token))
        XCTAssertTrue(LiveRideLink.isValidToken(try GroupCrypto.generateInviteToken()))
        XCTAssertFalse(LiveRideLink.isValidToken("AbCdEfGhIjKlMnOpQrStU"), "21 characters")
        XCTAssertFalse(LiveRideLink.isValidToken("AbCdEfGhIjKlMnOpQrSt+/"), "base64, not base64url")
        XCTAssertFalse(LiveRideLink.isValidToken("ÄbCdEfGhIjKlMnOpQrStUv"), "ASCII only")
        XCTAssertFalse(LiveRideLink.isValidToken(nil))
    }
}
