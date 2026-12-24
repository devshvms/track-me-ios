import WebKit
import XCTest
@testable import track_me_ios

/// TASK-456: the World host against a real WKWebView and a stand-in world page.
@MainActor
final class WorldHostControllerTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }

    func testBridgeRoundTripQueuesCallsUntilInitAndReachesReady() throws {
        let page = try writePage("""
        window.TrackMeWorld = {
          init(o) {
            TrackMeHost.postMessage(JSON.stringify({type: 'ready', firstFrameMs: 42.4, tier: 'medium', lang: o.lang}));
            return Promise.resolve('a value the host ignores');
          },
          camera(o) {
            TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: o.preset}));
          }
        };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page)
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        controller.send(.camera(.bird))   // before the page loads: queued behind init
        _ = controller.makeWebView()

        waitUntil { hudEvents.count == 1 }
        XCTAssertEqual(controller.state.phase, .ready(tier: .medium))
        XCTAssertEqual(controller.state.firstFrameMs, 42)
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "bird")])
        controller.tearDown()
    }

    func testMissingPageFallsBackAtOnce() {
        let controller = WorldHostController(initOptions: Self.options, pageURL: nil)
        _ = controller.makeWebView()
        XCTAssertEqual(controller.state.phase, .fallback(.loadFailed))
    }

    func testPageWithoutTheModuleFallsBackWhenInitThrows() throws {
        let page = try writePage("/* no TrackMeWorld here */")
        let controller = WorldHostController(initOptions: Self.options, pageURL: page)
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.bridgeCallFailed))
        controller.tearDown()
    }

    func testWorldThatNeverSaysReadyFallsBackAtTheDeadline() throws {
        let page = try writePage("window.TrackMeWorld = { init() {} };")
        let controller = WorldHostController(initOptions: Self.options, pageURL: page,
                                             deadlines: WorldHostDeadlines(ready: 0.5, restore: 3))
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.readyTimeout))
        controller.tearDown()
    }

    func testTrackMeHostExistsBeforeTheWorldScriptRuns() throws {
        // The world posts at load time; the document-start shim must already be there.
        let page = try writePage("""
        window.TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: typeof window.webkit.messageHandlers.trackmeWorld}));
        window.TrackMeWorld = { init() {} };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page)
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        _ = controller.makeWebView()
        waitUntil { !hudEvents.isEmpty }
        // The old `trackmeWorld` handler is gone.
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "undefined")])
        XCTAssertFalse(controller.state.isShowingFallback)
        controller.tearDown()
    }

    func testWorldErrorMessageFallsBack() throws {
        let page = try writePage("""
        window.TrackMeWorld = { init() { window.TrackMeHost.postMessage(JSON.stringify({type: 'error', code: 'no_webgl'})); } };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page)
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.worldError(code: "no_webgl")))
        controller.tearDown()
    }

    // MARK: Helpers

    private static let options = WorldInitOptions(
        dpr: 3, quality: .auto, reduceMotion: false, lang: "en", strings: [:], data: Data("{}".utf8)
    )

    private func writePage(_ script: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("world-host-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directories.append(directory)
        let page = directory.appendingPathComponent("world.html")
        try "<!doctype html><html><body><script>\(script)</script></body></html>"
            .write(to: page, atomically: true, encoding: .utf8)
        return page
    }

    private func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}
