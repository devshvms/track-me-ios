import XCTest
@testable import track_me_ios

final class TrackingConfigTests: XCTestCase {
    func testTransientFixDoesNotRearmPauseTelemetryAfterOneMinute() {
        let start = Date()
        XCTAssertFalse(HandsFreeReliabilityPolicy.shouldReportGpsPause(now: start.addingTimeInterval(60), previous: start))
        XCTAssertTrue(HandsFreeReliabilityPolicy.shouldReportGpsPause(now: start.addingTimeInterval(900), previous: start))
    }
    func testStationaryPauseWaitsButFreshMovementOverridesStaleAutoPause() {
        XCTAssertTrue(HandsFreeReliabilityPolicy.shouldWaitForMotionAfterPause(autoPaused: false, motionStationary: true, hasSample: true))
        XCTAssertFalse(HandsFreeReliabilityPolicy.shouldWaitForMotionAfterPause(autoPaused: true, motionStationary: false, hasSample: true))
        XCTAssertFalse(HandsFreeReliabilityPolicy.shouldWaitForMotionAfterPause(autoPaused: false, motionStationary: false, hasSample: false))
    }
    func testShouldRearmOnInvoluntaryPause() {
        // True for tracking or gpsLost
        XCTAssertTrue(TrackingManager.shouldRearmOnInvoluntaryPause(state: .tracking))
        XCTAssertTrue(TrackingManager.shouldRearmOnInvoluntaryPause(state: .gpsLost))

        // False for idle, paused, storageLow
        XCTAssertFalse(TrackingManager.shouldRearmOnInvoluntaryPause(state: .idle))
        XCTAssertFalse(TrackingManager.shouldRearmOnInvoluntaryPause(state: .paused))
        XCTAssertFalse(TrackingManager.shouldRearmOnInvoluntaryPause(state: .storageLow))
    }
}
