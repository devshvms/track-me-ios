import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the share sheet's decisions match Android's `LiveRideShareSheetContent`.
@MainActor
final class LiveRideSharePresentationTests: XCTestCase {
    private func active(role: LiveRideRole = .host, link: String? = "https://trackme.shvms.in/live/s1?invite=t",
                        riders: Int? = 2, watchers: Int? = 3) -> LiveRideState {
        var state = LiveRideState()
        state.status = .active
        state.role = role
        state.sessionId = "s1"
        state.activity = .walk
        state.shareLink = link
        state.ridersCount = riders
        state.watchersCount = watchers
        return state
    }

    private func setup(_ p: LiveRideSharePresentation) throws
        -> (showsSwitch: Bool, showsDuration: Bool, action: LiveRideSharePresentation.StartAction, label: String, enabled: Bool) {
        guard case let .setup(showsSwitch, showsDuration, action, label, enabled) = p.mode else {
            XCTFail("expected the setup mode"); throw XCTSkip()
        }
        return (showsSwitch, showsDuration, action, label, enabled)
    }

    func testAnActiveHostSeesCountsTheLinkAndStop() {
        let p = LiveRideSharePresentation(state: active(), activity: .cycle, isAuthenticated: true,
                                          isRecordingActive: true, offersRideWithoutLive: false,
                                          shareLiveEnabled: true, localeCode: "en")
        XCTAssertEqual(p.mode, .active(headline: "2 walking · 3 watching",
                                       link: "https://trackme.shvms.in/live/s1?invite=t", stopLabel: "Stop live ride"))
        XCTAssertEqual(p.noun, "live walk", "a live session names its own activity, not the one picked")
        XCTAssertEqual(p.title, "Live ride")
        XCTAssertNil(p.authNotice)
    }

    func testAJoinedRiderLeavesAndUnknownCountsFallBackToTheNoun() {
        let p = LiveRideSharePresentation(state: active(role: .joinedRider, link: "  ", riders: nil, watchers: nil),
                                          activity: .walk, isAuthenticated: true, isRecordingActive: true,
                                          offersRideWithoutLive: false, shareLiveEnabled: true, localeCode: "en")
        XCTAssertEqual(p.mode, .active(headline: "live walk", link: nil, stopLabel: "Leave live ride"))
    }

    func testBeforeARideTheSwitchDecidesBetweenStartAndShareAndAPlainStart() throws {
        let on = try setup(LiveRideSharePresentation(state: LiveRideState(), activity: .run, isAuthenticated: true,
                                                     isRecordingActive: false, offersRideWithoutLive: true,
                                                     shareLiveEnabled: true, localeCode: "en"))
        XCTAssertTrue(on.showsSwitch)
        XCTAssertTrue(on.showsDuration)
        XCTAssertEqual(on.action, .startAndShare)
        XCTAssertEqual(on.label, "Start & share")
        XCTAssertTrue(on.enabled)

        let off = try setup(LiveRideSharePresentation(state: LiveRideState(), activity: .run, isAuthenticated: false,
                                                      isRecordingActive: false, offersRideWithoutLive: true,
                                                      shareLiveEnabled: false, localeCode: "en"))
        XCTAssertTrue(off.showsSwitch)
        XCTAssertFalse(off.showsDuration, "no durations when nothing will be shared")
        XCTAssertEqual(off.action, .rideWithoutLive)
        XCTAssertEqual(off.label, "Start")
        XCTAssertTrue(off.enabled, "a plain start needs no account")
    }

    func testDuringARideItGoesLiveAndNeedsAnAccount() throws {
        let signedIn = try setup(LiveRideSharePresentation(state: LiveRideState(), activity: .cycle, isAuthenticated: true,
                                                           isRecordingActive: true, offersRideWithoutLive: true,
                                                           shareLiveEnabled: false, localeCode: "en"))
        XCTAssertFalse(signedIn.showsSwitch, "a recording ride can't skip live")
        XCTAssertTrue(signedIn.showsDuration)
        XCTAssertEqual(signedIn.action, .goLive)
        XCTAssertEqual(signedIn.label, "Go live")
        XCTAssertTrue(signedIn.enabled)

        let signedOut = LiveRideSharePresentation(state: LiveRideState(), activity: .cycle, isAuthenticated: false,
                                                  isRecordingActive: true, offersRideWithoutLive: false,
                                                  shareLiveEnabled: true, localeCode: "en")
        XCTAssertFalse(try setup(signedOut).enabled)
        XCTAssertEqual(signedOut.authNotice, "Sign in to share your live location.")
        XCTAssertFalse(signedOut.isInviteEnabled)
    }

    func testWhileStartingTheButtonWaits() throws {
        var starting = LiveRideState()
        starting.status = .starting
        let p = LiveRideSharePresentation(state: starting, activity: .car, isAuthenticated: true,
                                          isRecordingActive: false, offersRideWithoutLive: false,
                                          shareLiveEnabled: true, localeCode: "en")
        XCTAssertTrue(p.isStarting)
        XCTAssertFalse(try setup(p).enabled)
    }

    func testDurationsStopAtFourHoursAndAreLocalized() {
        let en = LiveRideSharePresentation(state: LiveRideState(), activity: .walk, isAuthenticated: true,
                                           isRecordingActive: true, offersRideWithoutLive: false,
                                           shareLiveEnabled: true, localeCode: "en")
        XCTAssertEqual(en.durationChips.map(\.minutes), [30, 60, 120, 240])
        XCTAssertEqual(en.durationChips.map(\.label), ["30 min", "1 hr", "2 hr", "4 hr"])
        XCTAssertEqual(LiveRideSharePresentation.defaultDurationMinutes, 60)
        XCTAssertEqual(en.durationNote, "Live ride links stay active for up to 4 hours.")

        let hi = LiveRideSharePresentation(state: LiveRideState(), activity: .walk, isAuthenticated: true,
                                           isRecordingActive: true, offersRideWithoutLive: false,
                                           shareLiveEnabled: true, localeCode: "hi")
        XCTAssertNotEqual(hi.durationChips[0].label, "30 min")
        XCTAssertNotEqual(hi.title, en.title)
        XCTAssertNotEqual(hi.watchersTitle, en.watchersTitle)
    }
}
