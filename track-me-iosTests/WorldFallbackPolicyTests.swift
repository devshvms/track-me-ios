import XCTest
@testable import track_me_ios

final class WorldFallbackPolicyTests: XCTestCase {
    func testReduceMotionAndLowPowerShowTheFrameWithoutTheWorldAsOnAndroid() {
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: false), "reduce_motion")
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: false, lowPower: true), "battery")
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: true), "reduce_motion", "Reduce Motion wins")
        XCTAssertNil(WorldFallbackPolicy.hostReason(reduceMotion: false, lowPower: false))
    }

    func testShow3DLiftsReduceMotionAndLowPowerAndOnlyThoseGetThePausedLine() {
        XCTAssertNil(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: true, forceLive3D: true))
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: true, lowPower: false, forceLive3D: false), "reduce_motion")
        XCTAssertEqual(WorldFallbackPolicy.hostReason(reduceMotion: false, lowPower: true, forceLive3D: false), "battery")
        XCTAssertEqual(WorldFallbackPolicy.pausedLineKey(host: "battery"), "worldPausedBattery")
        XCTAssertEqual(WorldFallbackPolicy.pausedLineKey(host: "reduce_motion"), "worldPausedMotion")
        XCTAssertNil(WorldFallbackPolicy.pausedLineKey(host: "no_webgl"), "a failure has no Show 3D")
        XCTAssertNil(WorldFallbackPolicy.pausedLineKey(host: nil))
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

    func testQualityChangesReportOnlyARealLowFpsTierDrop() {
        let drop = WorldFallbackPolicy.qualityChanged(from: .high, to: .medium, reason: "low_fps")
        XCTAssertEqual(drop?.name, "world_quality_changed")
        XCTAssertEqual(drop?.properties, ["from": "high", "to": "medium", "reason": "low_fps"])
        XCTAssertNil(WorldFallbackPolicy.qualityChanged(from: .medium, to: .medium, reason: "low_fps"), "no change")
        XCTAssertNil(WorldFallbackPolicy.qualityChanged(from: nil, to: .low, reason: "low_fps"), "before ready")
        XCTAssertNil(WorldFallbackPolicy.qualityChanged(from: .low, to: .medium, reason: "recovered"), "only low_fps, as Android")
    }

    @MainActor
    func testTheControllerReportsTheWorldsTierDrop() {
        let controller = WorldHostController(initOptions: WorldInitOptions(dpr: 2, quality: .auto, reduceMotion: false, lang: "en",
                                                                           strings: [:], data: Data("{}".utf8)),
                                             pageURL: nil)
        var sent: [HomeViewTelemetryEvent] = []
        controller.onTelemetry = { sent.append($0) }
        controller.receive(["type": "tier", "tier": "low", "fpsMedian": 20, "reason": "low_fps"])
        XCTAssertTrue(sent.isEmpty, "not before ready")
        controller.receive(["type": "ready", "firstFrameMs": 900, "tier": "high"])
        controller.receive(["type": "tier", "tier": "medium", "fpsMedian": 24, "reason": "low_fps"])
        controller.receive(["type": "tier", "tier": "medium", "fpsMedian": 23, "reason": "low_fps"])
        XCTAssertEqual(sent.map(\.properties), [["from": "high", "to": "medium", "reason": "low_fps"]])
    }
}
