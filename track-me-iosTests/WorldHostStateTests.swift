import XCTest
@testable import track_me_ios

/// TASK-456: what the World host shows. Any failure ends in the 2.5D fallback, and stays there.
@MainActor
final class WorldHostStateTests: XCTestCase {
    func testStartsLoadingWithoutFallback() {
        let state = WorldHostState()
        XCTAssertEqual(state.phase, .loading)
        XCTAssertFalse(state.isShowingFallback)
        XCTAssertNil(state.firstFrameMs)
    }

    func testReadyRecordsTierAndFirstFrameOnce() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 1200, tier: .medium))
        state.apply(.ready(firstFrameMs: 9999, tier: .low))
        XCTAssertEqual(state.phase, .ready(tier: .medium))
        XCTAssertEqual(state.firstFrameMs, 1200)
    }

    func testTierChangesFollowTheWorld() {
        var state = WorldHostState()
        state.apply(.tier(.low, fpsMedian: 20, reason: "early"))
        XCTAssertEqual(state.phase, .loading, "a tier before ready doesn't skip loading")
        state.apply(.ready(firstFrameMs: 900, tier: .medium))
        state.apply(.tier(.low, fpsMedian: 27.5, reason: "auto_step_down"))
        XCTAssertEqual(state.phase, .ready(tier: .low))
        XCTAssertEqual(state.lastFpsMedian, 27.5)
    }

    func testContextLossAndRestoreKeepTheTier() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 900, tier: .high))
        state.apply(.contextLost)
        XCTAssertEqual(state.phase, .restoring(tier: .high))
        state.apply(.tier(.medium, fpsMedian: 31, reason: "restore"))
        state.apply(.contextRestored)
        XCTAssertEqual(state.phase, .ready(tier: .medium))
    }

    func testContextNotRestoredInTimeFallsBack() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 900, tier: .high))
        state.apply(.contextLost)
        state.restoreDeadlinePassed()
        XCTAssertEqual(state.phase, .fallback(.contextNotRestored))
    }

    func testRestoreDeadlineIsIgnoredOnceRestored() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 900, tier: .high))
        state.apply(.contextLost)
        state.apply(.contextRestored)
        state.restoreDeadlinePassed()
        XCTAssertEqual(state.phase, .ready(tier: .high))
    }

    func testNoReadyBeforeTheDeadlineFallsBack() {
        var state = WorldHostState()
        state.readyDeadlinePassed()
        XCTAssertEqual(state.phase, .fallback(.readyTimeout))
    }

    func testReadyDeadlineIsIgnoredAfterReady() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 900, tier: .low))
        state.readyDeadlinePassed()
        XCTAssertEqual(state.phase, .ready(tier: .low))
    }

    func testWorldErrorFallsBackWithItsCode() {
        var state = WorldHostState()
        state.apply(.error(code: "no_webgl"))
        XCTAssertEqual(state.phase, .fallback(.worldError(code: "no_webgl")))
        XCTAssertTrue(state.isShowingFallback)
    }

    func testFallbackIsStickyAndKeepsTheFirstReason() {
        var state = WorldHostState()
        state.fail(.webContentTerminated)
        state.apply(.ready(firstFrameMs: 900, tier: .high))
        state.apply(.contextRestored)
        state.apply(.error(code: "later"))
        state.fail(.loadFailed)
        XCTAssertEqual(state.phase, .fallback(.webContentTerminated))
    }

    func testVisibilityPausesOffScreenOrInBackgroundAndResumesOnce() {
        var visibility = WorldVisibility()
        XCTAssertNil(visibility.update(sceneActive: true, onScreen: true), "starts running")
        XCTAssertEqual(visibility.update(sceneActive: false, onScreen: true), .pause)
        XCTAssertNil(visibility.update(sceneActive: false, onScreen: true), "no repeat while paused")
        XCTAssertNil(visibility.update(sceneActive: true, onScreen: false), "still off screen")
        XCTAssertEqual(visibility.update(sceneActive: true, onScreen: true), .resume)
        XCTAssertEqual(visibility.update(sceneActive: true, onScreen: false), .pause)
        XCTAssertTrue(visibility.isPaused)
    }

    func testCheckpointEventsDontChangeThePhase() {
        var state = WorldHostState()
        state.apply(.ready(firstFrameMs: 900, tier: .medium))
        state.apply(.checkpointTap(id: "river_bridge"))
        state.apply(.crossed(ids: ["city_gate"]))
        XCTAssertEqual(state.phase, .ready(tier: .medium))
    }
}
