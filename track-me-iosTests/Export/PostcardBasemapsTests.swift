import CoreGraphics
import XCTest
@testable import track_me_ios

/// iOS #45 review: export readiness follows the card actually shown, whatever order captures land in.
/// Captures are held open by `HeldCapture` and released by the test, so every interleaving is exact.
@MainActor
final class PostcardBasemapsTests: XCTestCase {

    /// A capture per card size that only returns when the test releases it.
    @MainActor
    private final class HeldCapture {
        private var waiting: [ShareCardSize: [CheckedContinuation<CardBackdrop?, Never>]] = [:]
        private(set) var started: [ShareCardSize] = []

        func capture(_ content: ShareCardContent) async -> CardBackdrop? {
            started.append(content.size)
            return await withCheckedContinuation { waiting[content.size, default: []].append($0) }
        }

        func isWaiting(_ size: ShareCardSize) -> Bool { !(waiting[size] ?? []).isEmpty }

        func release(_ size: ShareCardSize, with backdrop: CardBackdrop?) {
            waiting.removeValue(forKey: size)?.forEach { $0.resume(returning: backdrop) }
        }
    }

    private let loop: [TemplateCoordinate] = (0..<60).map { i in
        let t = Double(i) / 59 * 2 * Double.pi
        return TemplateCoordinate(latitude: 12.97 + 0.01 * sin(t), longitude: 77.59 + 0.02 * cos(t))
    }

    private func content(_ size: ShareCardSize = .square, composition: ShareCardComposition = .postcard,
                         route: Bool = true) -> ShareCardContent {
        let facts = ShareCardFacts(
            title: "Evening ride",
            figures: [.distance: ShareCardFigure(label: "Distance", value: "8.4 km")],
            route: ShareCardRoute(runs: [loop], joins: [], runIntensities: nil, fastestSegment: nil, endsTrimmed: true),
            placeStart: nil, placeFinish: nil,
            dateLine: "Tue 22 Dec",
            badges: [],
            riderCondition: nil,
            elevation: nil,
            splits: [],
            rideLink: nil
        )
        var choices = ShareCardChoices()
        choices.composition = composition
        choices.size = size
        choices.showRoute = route
        choices.fields = [.distance]
        return ShareCardContent(facts: facts, choices: choices)
    }

    private func backdrop() -> CardBackdrop {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return CardBackdrop(image: context.makeImage()!, runs: [], joins: [])
    }

    /// Yields to the main actor until `condition` holds (captures run as main-actor tasks).
    private func settle(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1_000 where !condition() { await Task.yield() }
        XCTAssertTrue(condition(), "never settled", file: file, line: line)
    }

    private func make() -> (PostcardBasemaps, HeldCapture) {
        let held = HeldCapture()
        return (PostcardBasemaps(capture: { await held.capture($0) }), held)
    }

    /// Codex's sequence: square cached → story loading → back to square → story again before it lands.
    func testReturningToACachedSizeDoesNotReadyTheSizeStillLoading() async {
        let (basemaps, held) = make()
        XCTAssertEqual(basemaps.lookup(content(.square)), .loading)
        await settle { held.isWaiting(.square) }
        held.release(.square, with: backdrop())
        await settle { basemaps.lookup(content(.square)) != .loading }
        XCTAssertEqual(basemaps.lookup(content(.square)), .ready(backdrop()))

        XCTAssertEqual(basemaps.lookup(content(.story)), .loading)
        await settle { held.isWaiting(.story) }
        XCTAssertEqual(basemaps.lookup(content(.square)), .ready(backdrop()), "the cached size is ready")
        let storyAgain = basemaps.lookup(content(.story))
        XCTAssertEqual(storyAgain, .loading)
        XCTAssertFalse(storyAgain.isExportReady, "re-entering the loading size must not export the plain card")
        XCTAssertEqual(held.started, [.square, .story], "the story capture is not started twice")

        held.release(.story, with: backdrop())
        await settle { basemaps.lookup(content(.story)) != .loading }
        XCTAssertTrue(basemaps.lookup(content(.story)).isExportReady)
    }

    /// Leaving a loading postcard: the receipt and stickers are ready at once, and the late capture
    /// only fills the cache.
    func testOtherCompositionsAreReadyWhileAPostcardLoads() async {
        let (basemaps, held) = make()
        var captures = 0
        basemaps.onCapture = { captures += 1 }
        XCTAssertEqual(basemaps.lookup(content(.square)), .loading)
        await settle { held.isWaiting(.square) }

        XCTAssertEqual(basemaps.lookup(content(composition: .receipt)), .notNeeded)
        XCTAssertTrue(basemaps.lookup(content(composition: .receipt)).isExportReady)
        XCTAssertEqual(basemaps.lookup(content(composition: .photoStickers)), .notNeeded)

        held.release(.square, with: backdrop())
        await settle { captures == 1 }
        XCTAssertEqual(basemaps.lookup(content(composition: .receipt)), .notNeeded)
        XCTAssertEqual(basemaps.lookup(content(.square)), .ready(backdrop()), "cached for when the postcard returns")
    }

    /// A capture that fails (offline) completes as the plain ground: ready, and never retried.
    func testFailedCaptureIsReadyOnThePlainGround() async {
        let (basemaps, held) = make()
        XCTAssertEqual(basemaps.lookup(content(.story)), .loading)
        await settle { held.isWaiting(.story) }
        held.release(.story, with: nil)
        await settle { basemaps.lookup(content(.story)) != .loading }

        let lookup = basemaps.lookup(content(.story))
        XCTAssertEqual(lookup, .ready(nil))
        XCTAssertTrue(lookup.isExportReady)
        XCTAssertEqual(held.started, [.story], "a failed capture is not retried on every render")
    }

    /// A capture landing for a size the card has left leaves the shown size loading.
    func testAStaleCompletionDoesNotReadyTheVisibleCard() async {
        let (basemaps, held) = make()
        _ = basemaps.lookup(content(.square))
        await settle { held.isWaiting(.square) }
        _ = basemaps.lookup(content(.story))
        await settle { held.isWaiting(.story) }

        held.release(.square, with: backdrop())
        await settle { basemaps.lookup(content(.square)) != .loading }
        XCTAssertEqual(basemaps.lookup(content(.story)), .loading)
    }

    func testRouteOffNeedsNoBasemap() {
        let (basemaps, held) = make()
        XCTAssertEqual(basemaps.lookup(content(route: false)), .notNeeded)
        XCTAssertTrue(held.started.isEmpty)
    }
}
