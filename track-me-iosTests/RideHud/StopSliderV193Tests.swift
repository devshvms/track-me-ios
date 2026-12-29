import SwiftUI
import XCTest
@testable import track_me_ios

/// The v1.9.3 stop slider is back (shvm, 29 Dec 18:14; `qa/1.9.8/stop-slider/SPEC.md`): equal halves,
/// the whole red capsule slides over the pause half to the left end of the button, commit at 75%.
/// Mirrors Android's `StopSliderTest` (#130).
@MainActor
final class StopSliderV193Tests: XCTestCase {
    /// 375 pt phone - 24 pt outer - 32 pt card padding - 104 pt Live pill - 10 pt gap.
    private let compactWidth: CGFloat = 375 - 24 - 32 - 104 - 10
    /// The same on a 402 pt phone (iPhone 17 Pro).
    private let regularWidth: CGFloat = 402 - 24 - 32 - 104 - 10

    func testEqualHalvesAndTheRedTravelsTheWholePauseHalf() {
        for width in [compactWidth, regularWidth, 327] {
            let sizing = RideStopSliderPolicy.layout(availableWidth: width)
            XCTAssertEqual(sizing.redWidth, width / 2, accuracy: 0.001, "red half at \(width)")
            XCTAssertEqual(sizing.pauseWidth, width / 2, accuracy: 0.001, "pause half at \(width)")
            XCTAssertEqual(sizing.maxSlide, width / 2, accuracy: 0.001, "travel at \(width)")
        }
        // The pause half keeps a 44 pt target on a 375 pt phone with the Live pill shown.
        XCTAssertGreaterThanOrEqual(RideStopSliderPolicy.layout(availableWidth: compactWidth).pauseWidth, 44)
    }

    func testTheRedReachesTheLeftEndOfTheButton() {
        let width = regularWidth
        let half = width / 2
        XCTAssertEqual(RideStopSliderPolicy.redLeadingX(availableWidth: width, dragOffset: 0), half, accuracy: 0.001)
        XCTAssertEqual(RideStopSliderPolicy.redLeadingX(availableWidth: width, dragOffset: -half / 2), half / 2, accuracy: 0.001)
        XCTAssertEqual(RideStopSliderPolicy.redLeadingX(availableWidth: width, dragOffset: -half), 0, accuracy: 0.001)
        // Clamped: never past the left end, never right of the middle.
        XCTAssertEqual(RideStopSliderPolicy.redLeadingX(availableWidth: width, dragOffset: -width * 3), 0, accuracy: 0.001)
        XCTAssertEqual(RideStopSliderPolicy.redLeadingX(availableWidth: width, dragOffset: 40), half, accuracy: 0.001)
    }

    func testCommitAtThreeQuartersOfTheHalfAndEarlierReleasesSpringBack() {
        for width in [compactWidth, regularWidth] {
            let maxSlide = RideStopSliderPolicy.layout(availableWidth: width).maxSlide
            XCTAssertEqual(RideStopSliderPolicy.stopDragDistance(availableWidth: width), width / 2 * 0.75, accuracy: 0.001)
            // Slide and return, or a release at 60%: no stop.
            XCTAssertFalse(RideStopSliderPolicy.shouldStop(translation: -maxSlide * 0.6, maxSlide: maxSlide))
            XCTAssertFalse(RideStopSliderPolicy.shouldStop(translation: -maxSlide * 0.749, maxSlide: maxSlide))
            XCTAssertTrue(RideStopSliderPolicy.shouldStop(translation: -maxSlide * 0.75, maxSlide: maxSlide))
            // A tap only nudges; it never reaches the commit.
            XCTAssertFalse(RideStopSliderPolicy.shouldStop(
                translation: -maxSlide * RideStopSliderPolicy.tapNudgeFraction,
                maxSlide: maxSlide
            ))
        }
        // The 1.9.3 travel is longer than 1.9.8's: at least 76 pt at 375 pt with the Live pill.
        XCTAssertGreaterThanOrEqual(RideStopSliderPolicy.stopDragDistance(availableWidth: compactWidth), 76)
    }

    func testTouchLockStillBlocksAndCancelsTheStop() {
        var state = RideStopControlState()
        XCTAssertFalse(state.beginPendingStop(isTouchLocked: true), "locked: no slide")
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertFalse(state.isInteractive(isTouchLocked: false), "pause is off while stopping")
        // Locked during the glide: the stop does not happen.
        XCTAssertFalse(state.completePendingStop(isTouchLocked: true))
        XCTAssertFalse(state.isPendingStop)
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertTrue(state.completePendingStop(isTouchLocked: false))
        XCTAssertTrue(state.isPendingStop, "Stopping... stays until the stop is real")
    }

    /// Proof frames for `qa/1.9.8/stop-slider/`: rest, half way, near the left end, stopped; riding and
    /// paused; light and dark. Runs only when `TRACKME_RENDER_DIR` is set.
    func testRenderSliderFrames() throws {
        guard let dir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"], !dir.isEmpty else {
            throw XCTSkip("Set TRACKME_RENDER_DIR to write the slider frames")
        }
        let outDir = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let width = regularWidth
        let half = width / 2
        let frames: [(String, CGFloat?, Bool)] = [
            ("rest", nil, false),
            ("half way", -half * 0.5, false),
            ("near the left end", -half * 0.95, false),
            ("stopped", -half, true),
        ]

        for scheme in [ColorScheme.light, .dark] {
            let sheet = VStack(alignment: .leading, spacing: 12) {
                ForEach([false, true], id: \.self) { paused in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(frames, id: \.0) { frame in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(paused ? "paused" : "riding"), \(frame.0)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                UnifiedPauseStopSlider(
                                    isPaused: paused,
                                    onPauseToggle: {},
                                    onStop: {},
                                    previewDragOffset: frame.1,
                                    previewStopping: frame.2
                                )
                                .frame(width: width, height: 56)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(scheme == .dark ? Color.black : Color.white)
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: sheet)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage, "render \(scheme)")
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: outDir.appendingPathComponent("ios-stop-slider-frames-\(scheme == .dark ? "dark" : "light").png"))
        }
    }
}
