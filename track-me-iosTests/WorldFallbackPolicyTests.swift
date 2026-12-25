import XCTest
@testable import track_me_ios

final class WorldFallbackPolicyTests: XCTestCase {
    func testReduceMotionAndLowPowerShowTheFrameWithoutTheWorldAsOnAndroid() {
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: false), "reduce_motion")
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: false, lowPower: true), "battery")
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: true), "reduce_motion", "Reduce Motion wins")
        XCTAssertNil(WorldFallbackPolicy.hostReason(reduceMotion: false, lowPower: false))
    }

    func testHostFailuresReportTheSpecsReasons() {
        XCTAssertEqual(WorldFallbackReason.contextNotRestored.telemetryReason, "context_lost")
        for reason: WorldFallbackReason in [.worldError(code: "no_webgl"), .worldError(code: "other"), .loadFailed,
                                            .readyTimeout, .webContentTerminated, .bridgeCallFailed] {
            XCTAssertEqual(reason.telemetryReason, "no_webgl", "\(reason)")
        }
    }

    func testTheShownReasonIsTheHostsFirstThenTheWorldsAndNoneWhileItRuns() {
        XCTAssertEqual(WorldFallbackPolicy.shownReason(host: "battery", phase: .fallback(.loadFailed)), "battery")
        XCTAssertEqual(WorldFallbackPolicy.shownReason(host: nil, phase: .fallback(.contextNotRestored)), "context_lost")
        XCTAssertNil(WorldFallbackPolicy.shownReason(host: nil, phase: .loading))
        XCTAssertNil(WorldFallbackPolicy.shownReason(host: nil, phase: .ready(tier: .medium)))
        let event = WorldFallbackPolicy.shownEvent("reduce_motion")
        XCTAssertEqual(event.name, "world_fallback_shown")
        XCTAssertEqual(event.properties, ["reason": "reduce_motion"], "an enum only: nothing about the rider or the place")
    }
}
