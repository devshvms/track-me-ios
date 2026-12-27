import XCTest
@testable import track_me_ios

/// Product 27 Dec 07:05 (item 3): "This group has ended. Your ride is still recording." clears
/// when that ride ends, and stays clear of the 2026 | 2027 switch.
@MainActor
final class GroupEndNoticeTests: XCTestCase {
    func testTheStillRecordingNoticeEndsWithTheRide() {
        let recording = GroupEndNotice(reason: .ended, rideStillRecording: true)
        XCTAssertNil(GroupEndNotice.afterRideEnded(recording))
        XCTAssertNil(GroupEndNotice.afterRideEnded(GroupEndNotice(reason: .expired, rideStillRecording: true)))
        let notRecording = GroupEndNotice(reason: .ended, rideStillRecording: false)
        XCTAssertEqual(GroupEndNotice.afterRideEnded(notRecording), notRecording, "true after the ride too: waits for OK")
        let removed = GroupEndNotice(reason: .removed, rideStillRecording: false)
        XCTAssertEqual(GroupEndNotice.afterRideEnded(removed), removed)
        XCTAssertNil(GroupEndNotice.afterRideEnded(nil))
    }

    func testTheManagerClearsItWhenTheRideEnds() {
        let manager = GroupRideManager()
        manager.endNotice = GroupEndNotice(reason: .ended, rideStillRecording: true)
        manager.rideEnded()
        XCTAssertNil(manager.endNotice, "a later ride must not bring it back either")

        manager.endNotice = GroupEndNotice(reason: .ended, rideStillRecording: false)
        manager.rideEnded()
        XCTAssertEqual(manager.endNotice, GroupEndNotice(reason: .ended, rideStillRecording: false))
    }

    func testOnAnIdleHomeTheBannerSitsBelowTheSwitch() {
        XCTAssertEqual(GroupEndNoticeLayout.topClearance(toggleShown: true, idleHome: true, world: false, tryHintShown: false), 62)
        XCTAssertEqual(GroupEndNoticeLayout.topClearance(toggleShown: true, idleHome: true, world: false, tryHintShown: true), 100,
                       "below the Try the 2027 home bubble too")
        XCTAssertEqual(GroupEndNoticeLayout.topClearance(toggleShown: true, idleHome: true, world: true, tryHintShown: false), 68)
        XCTAssertEqual(GroupEndNoticeLayout.topClearance(toggleShown: true, idleHome: false, world: false, tryHintShown: false), 0,
                       "during a ride the switch is gone")
        XCTAssertEqual(GroupEndNoticeLayout.topClearance(toggleShown: false, idleHome: true, world: false, tryHintShown: false), 0,
                       "no switch, nothing to clear")
    }
}
