import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): links reach the join sheet only while Live ride is on; watcher add-links never
/// do; the join's location messages are Android's.
@MainActor
final class LiveRideJoinRequestTests: XCTestCase {
    private let token = "AbCdEfGhIjKlMnOpQrStUv"

    func testALiveRideLinkWaitsForTheSheetOnlyWhileLiveRideIsOn() throws {
        let request = LiveRideJoinRequest(report: { _ in })
        let link = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/sess_1234#\(token)"))

        XCTAssertFalse(request.handle(link, liveRideOn: false), "off: today's live-share handler keeps the link")
        XCTAssertNil(request.pending)

        XCTAssertTrue(request.handle(link, liveRideOn: true))
        XCTAssertEqual(request.pending?.invite.sessionId, "sess_1234")
        XCTAssertEqual(request.pending?.invite.inviteToken, token)

        request.consume()
        XCTAssertNil(request.pending)
    }

    func testAGroupLinkBecomesAnInvitationAndAWatcherLinkNever() throws {
        let request = LiveRideJoinRequest(report: { _ in })
        let group = try XCTUnwrap(URL(string: "https://trackme.shvms.in/g/#\(token)"))
        XCTAssertTrue(request.handle(group, liveRideOn: true), "§14: a legacy group invite opens the join sheet")

        let fresh = LiveRideJoinRequest(report: { _ in })
        let watcher = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/watcher?code=abcdEFGH1234"))
        XCTAssertFalse(fresh.handle(watcher, liveRideOn: true), "trusted watcher links keep their own flow")
        XCTAssertNil(fresh.pending)
    }

    func testAnAcceptedLinkReportsLiveRideOpenedWithWhetherItCanJoin() throws {
        var events: [LiveRideTelemetryEvent] = []
        let request = LiveRideJoinRequest(report: { events.append($0) })
        let invite = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/sess_1234#\(token)"))
        let watchOnly = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/sess_1234"))
        let watcher = try XCTUnwrap(URL(string: "https://trackme.shvms.in/live/watcher?code=abcdEFGH1234"))

        XCTAssertFalse(request.handle(invite, liveRideOn: false))
        XCTAssertFalse(request.handle(watcher, liveRideOn: true))
        XCTAssertEqual(events, [], "off, or a watcher add-link: nothing opened, nothing reported")

        XCTAssertTrue(request.handle(invite, liveRideOn: true))
        XCTAssertTrue(request.handle(watchOnly, liveRideOn: true))
        XCTAssertEqual(events, [
            LiveRideTelemetry.opened(platform: .app, hasInvite: true),
            LiveRideTelemetry.opened(platform: .app, hasInvite: false),
        ])
        XCTAssertEqual(events.first?.name, "live_ride_opened")
        XCTAssertEqual(events.first?.properties["platform"], "app")
        XCTAssertEqual(events.last?.properties["has_invite"], false)
    }

    func testAnotherLinkReplacesThePendingOne() throws {
        let request = LiveRideJoinRequest(report: { _ in })
        request.open(LiveRideDeepLink(sessionId: "a"))
        let first = try XCTUnwrap(request.pending)
        request.open(LiveRideDeepLink(sessionId: "b"))
        XCTAssertEqual(request.pending?.invite.sessionId, "b")
        XCTAssertNotEqual(request.pending?.id, first.id, "a new sheet, not the old one with new text")
    }

    func testTheLocationMessagesAreAndroids() {
        XCTAssertEqual(LiveRideJoinHost.message(for: .precise, localeCode: "en"), "Precise location needed")
        XCTAssertEqual(LiveRideJoinHost.message(for: .request, localeCode: "en"), "Location Permission Required")
        XCTAssertEqual(LiveRideJoinHost.message(for: .deniedRecovery, localeCode: "en"), "Location Permission Required")
        XCTAssertEqual(LiveRideJoinHost.message(for: .precise, localeCode: "fr"), "Localisation précise requise")
        XCTAssertEqual(LiveRideJoinHost.message(for: .request, localeCode: "hi"), "स्थान अनुमति आवश्यक")
    }
}
