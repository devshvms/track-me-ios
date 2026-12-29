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

    func testLetFriendsJoinShowsBeforeAStartThatGoesLive() {
        // Product, 26 Dec 23:50: as on Android, the setup screen has "Let friends join".
        let idle = LiveRideState()
        let goesLive = LiveRideSharePresentation(state: idle, activity: .cycle, isAuthenticated: true,
                                                 isRecordingActive: false, offersRideWithoutLive: true,
                                                 shareLiveEnabled: true, localeCode: "en")
        XCTAssertTrue(goesLive.showsLetJoinAtSetup)
        XCTAssertEqual(goesLive.letJoinLabel, "Let friends join")
        XCTAssertEqual(goesLive.letJoinSubtitle, "Off means watching only")
        let recording = LiveRideSharePresentation(state: idle, activity: .cycle, isAuthenticated: true,
                                                  isRecordingActive: true, offersRideWithoutLive: false,
                                                  shareLiveEnabled: false, localeCode: "en")
        XCTAssertTrue(recording.showsLetJoinAtSetup, "Go live always goes live")
        let rideOnly = LiveRideSharePresentation(state: idle, activity: .cycle, isAuthenticated: true,
                                                 isRecordingActive: false, offersRideWithoutLive: true,
                                                 shareLiveEnabled: false, localeCode: "en")
        XCTAssertFalse(rideOnly.showsLetJoinAtSetup, "a ride without live has nobody to join")
        let live = LiveRideSharePresentation(state: active(), activity: .cycle, isAuthenticated: true,
                                             isRecordingActive: true, offersRideWithoutLive: false,
                                             shareLiveEnabled: true, localeCode: "en")
        XCTAssertFalse(live.showsLetJoinAtSetup, "a live ride has it on its board instead")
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

    func testALiveHostSeesTheShareBoard() throws {
        let link = "https://trackme.shvms.in/live/s1#AbCdEfGhIjKlMnOpQrStUv"
        let p = LiveRideSharePresentation(state: active(link: link), activity: .cycle, isAuthenticated: true,
                                          isRecordingActive: true, offersRideWithoutLive: false,
                                          shareLiveEnabled: true, autoNotifyWatchers: 2, localeCode: "en")
        let board = try XCTUnwrap(p.board)
        XCTAssertEqual(board.title, "Share this ride")
        XCTAssertEqual(board.body, "Anyone with the link can watch you on a map. Friends with TrackMe can also join and walk with you.")
        XCTAssertEqual(board.linkText, "trackme.shvms.in/live/s1", "no scheme and no token on screen")
        XCTAssertEqual(board.copyLabel, "Copy")
        XCTAssertEqual(board.shareLinkLabel, "Share link")
        XCTAssertTrue(board.showsLetJoin)
        XCTAssertEqual(board.letJoinSubtitle, "Off means watching only")
        XCTAssertTrue(board.showsNotify)
        XCTAssertEqual(board.notifySubtitle, "2 people get a notice when you stop")
        XCTAssertEqual(board.manageWatchersLabel, "Manage trusted watchers")
        XCTAssertEqual(board.ridersCount, 2)
        XCTAssertEqual(board.ridersAccessibilityLabel, "2 walking")
        XCTAssertEqual(board.ridersSystemImage, "figure.walk")
        XCTAssertEqual(board.watchersAccessibilityLabel, "3 watching")
        XCTAssertEqual(board.stopLabel, "Stop sharing")
    }

    func testTheBoardShowsTheLinkBeingHandedOutAndHidesSwitchesThatDontApply() throws {
        let p = LiveRideSharePresentation(
            state: active(link: "https://trackme.shvms.in/g/#AbCdEfGhIjKlMnOpQrStUv"), activity: .walk,
            isAuthenticated: true, isRecordingActive: true, offersRideWithoutLive: false, shareLiveEnabled: true,
            localeCode: "en"
        )
        let board = try XCTUnwrap(p.board)
        XCTAssertFalse(board.showsLetJoin, "a legacy invite has no session to watch")
        XCTAssertFalse(board.showsNotify, "the session started with no trusted watcher to notify")

        let watchOnly = LiveRideSharePresentation(
            state: active(link: "https://trackme.shvms.in/live/s1#AbCdEfGhIjKlMnOpQrStUv"), activity: .walk,
            isAuthenticated: true, isRecordingActive: true, offersRideWithoutLive: false, shareLiveEnabled: true,
            linkToShare: "https://trackme.shvms.in/live/s1", localeCode: "en"
        )
        XCTAssertEqual(watchOnly.board?.linkText, "trackme.shvms.in/live/s1")
        XCTAssertEqual(watchOnly.board?.showsLetJoin, true, "the switch stays to turn joining back on")

        let rider = LiveRideSharePresentation(
            state: active(role: .joinedRider, link: "https://trackme.shvms.in/live/s1#AbCdEfGhIjKlMnOpQrStUv"),
            activity: .walk, isAuthenticated: true, isRecordingActive: true, offersRideWithoutLive: false,
            shareLiveEnabled: true, autoNotifyWatchers: 2, localeCode: "en"
        )
        XCTAssertEqual(rider.board?.showsLetJoin, false, "only the host decides who can join")
        XCTAssertEqual(rider.board?.showsNotify, false)
        XCTAssertEqual(rider.board?.stopLabel, "Leave live ride")
    }

    func testNothingLiveHasNoBoard() {
        let p = LiveRideSharePresentation(state: LiveRideState(), activity: .walk, isAuthenticated: true,
                                          isRecordingActive: false, offersRideWithoutLive: true,
                                          shareLiveEnabled: true, localeCode: "en")
        XCTAssertNil(p.board)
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
        XCTAssertEqual(en.durationChips.map(\.minutes), [240, 30, 60, 120])
        XCTAssertEqual(en.durationChips.map(\.label), ["Until ride stops", "30 min", "1 hr", "2 hr"])
        XCTAssertEqual(LiveRideSharePresentation.defaultDurationMinutes, 240)
        XCTAssertEqual(en.durationNote, "Sharing stops when your ride ends, or after 4 hours.")
        XCTAssertEqual(en.note(forDurationMinutes: 60), "Live ride links stay active for up to 4 hours.")

        let timed = LiveRideSharePresentation(state: LiveRideState(), activity: .walk, isAuthenticated: true,
                                              isRecordingActive: true, offersRideWithoutLive: false,
                                              shareLiveEnabled: true, selectedDurationMinutes: 60, localeCode: "en")
        XCTAssertEqual(timed.durationNote, "Live ride links stay active for up to 4 hours.")

        let hi = LiveRideSharePresentation(state: LiveRideState(), activity: .walk, isAuthenticated: true,
                                           isRecordingActive: true, offersRideWithoutLive: false,
                                           shareLiveEnabled: true, localeCode: "hi")
        XCTAssertNotEqual(hi.durationChips[0].label, "Until ride stops")
        XCTAssertNotEqual(hi.durationChips[1].label, "30 min")
        XCTAssertNotEqual(hi.title, en.title)
        XCTAssertNotEqual(hi.watchersTitle, en.watchersTitle)
    }
}
