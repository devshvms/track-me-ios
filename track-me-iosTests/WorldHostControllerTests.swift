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
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient)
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
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient)
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.bridgeCallFailed))
        controller.tearDown()
    }

    func testWorldThatNeverSaysReadyFallsBackAtTheDeadline() throws {
        let page = try writePage("window.TrackMeWorld = { init() {} };")
        let controller = WorldHostController(initOptions: Self.options, pageURL: page,
                                             deadlines: WorldHostDeadlines(load: Self.patient.load, ready: 0.5, restore: 3))
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.readyTimeout))
        controller.tearDown()
    }

    func testReadyDeadlineCountsFromPageLoadNotFromCreatingTheWebView() throws {
        // A cold start: the page takes 3 s to load (web content process launch, parsing), then
        // the world answers `init` at once. That is slow, not broken, so it must reach `ready`.
        // The 2 s ready deadline is shorter than the load, so counting it from creating the web
        // view would fail; from page load it leaves room for the init round trip on a busy Mac.
        let page = try writePage("""
        const loadStart = Date.now(); while (Date.now() - loadStart < 3000) {}
        window.TrackMeWorld = {
          init() { TrackMeHost.postMessage(JSON.stringify({type: 'ready', firstFrameMs: 3100, tier: 'low'})); }
        };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page,
                                             deadlines: WorldHostDeadlines(load: Self.patient.load, ready: 2, restore: 3))
        _ = controller.makeWebView()
        waitUntil { controller.state.phase != .loading }
        XCTAssertEqual(controller.state.phase, .ready(tier: .low))
        controller.tearDown()
    }

    func testPageThatNeverFinishesLoadingFallsBackAtTheLoadDeadline() throws {
        let page = try writePage("""
        const loadStart = Date.now(); while (Date.now() - loadStart < 1500) {}
        window.TrackMeWorld = { init() {} };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page,
                                             deadlines: WorldHostDeadlines(load: 0.5, ready: Self.patient.ready, restore: 3))
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.loadFailed))
        controller.tearDown()
    }

    func testTrackMeHostExistsBeforeTheWorldScriptRuns() throws {
        // The world posts at load time; the document-start shim must already be there.
        let page = try writePage("""
        window.TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: typeof window.webkit.messageHandlers.trackmeWorld}));
        window.TrackMeWorld = { init() {} };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient)
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        _ = controller.makeWebView()
        waitUntil { !hudEvents.isEmpty }
        // The old `trackmeWorld` handler is gone.
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "undefined")])
        XCTAssertFalse(controller.state.isShowingFallback)
        controller.tearDown()
    }

    private func frameCache() -> WorldFrameCache {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("world-frame-\(UUID().uuidString)", isDirectory: true)
        directories.append(directory)
        return WorldFrameCache(directory: directory)
    }

    func testPauseSavesTheFrameForTheNextFirstPaintThenPauses() throws {
        let page = try writePage("""
        window.TrackMeWorld = {
          init() { TrackMeHost.postMessage(JSON.stringify({type: 'ready', firstFrameMs: 30, tier: 'medium'})); },
          snapshot(o) { return Promise.resolve('\(WorldFrameCacheTests.pngDataURL())'); },
          pause() { TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: 'paused'})); }
        };
        """)
        let cache = frameCache()
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient, frameCache: cache)
        XCTAssertNil(controller.cachedFrame)
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        controller.makeWebView().frame = CGRect(x: 0, y: 0, width: 40, height: 80)
        waitUntil { controller.showsLiveWorld }
        controller.setVisible(sceneActive: false, onScreen: true)
        waitUntil { !hudEvents.isEmpty }
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "paused")])
        XCTAssertNotNil(cache.load(lang: "en"))
        // The next Home paints that frame at once, before the world is ready.
        let next = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient, frameCache: cache)
        XCTAssertNotNil(next.cachedFrame)
        XCTAssertFalse(next.showsLiveWorld)
        controller.tearDown()
    }

    func testPauseStillGoesOutWhenTheSnapshotNeverAnswers() throws {
        let page = try writePage("""
        window.TrackMeWorld = {
          init() { TrackMeHost.postMessage(JSON.stringify({type: 'ready', firstFrameMs: 30, tier: 'low'})); },
          snapshot() { return new Promise(() => {}); },
          pause() { TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: 'paused'})); }
        };
        """)
        let cache = frameCache()
        let controller = WorldHostController(initOptions: Self.options, pageURL: page,
                                             deadlines: WorldHostDeadlines(load: Self.patient.load, ready: Self.patient.ready, restore: 3, pauseSnapshot: 0.3),
                                             frameCache: cache)
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        controller.makeWebView().frame = CGRect(x: 0, y: 0, width: 40, height: 80)
        waitUntil { controller.showsLiveWorld }
        controller.setVisible(sceneActive: true, onScreen: false)
        waitUntil { !hudEvents.isEmpty }
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "paused")])
        XCTAssertNil(cache.load(lang: "en"))
        controller.tearDown()
    }

    func testNoLiveWorldBeforeReady() throws {
        let page = try writePage("window.TrackMeWorld = { init() {} };")
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient, frameCache: frameCache())
        _ = controller.makeWebView()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(controller.showsLiveWorld, "init sent but no ready: the cached frame or 2.5D image stays")
        controller.tearDown()
    }

    func testWorldErrorMessageFallsBack() throws {
        let page = try writePage("""
        window.TrackMeWorld = { init() { window.TrackMeHost.postMessage(JSON.stringify({type: 'error', code: 'no_webgl'})); } };
        """)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient)
        _ = controller.makeWebView()
        waitUntil { controller.state.isShowingFallback }
        XCTAssertEqual(controller.state.phase, .fallback(.worldError(code: "no_webgl")))
        controller.tearDown()
    }

    // MARK: Build 142: the World after sleep (Product 28 Dec; Android #118/#120)

    func testKilledWebContentProcessGetsAFreshWebViewWithHomesStateNotTheFallback() throws {
        let page = try writePage(Self.livePage)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient,
                                             frameCache: frameCache())
        var hudEvents: [WorldEvent] = []
        controller.onWorldEvent = { hudEvents.append($0) }
        controller.send(.setProgress(minutes: 120, glowFromMinutes: nil))
        let first = controller.makeWebView()
        waitUntil { controller.state.phase == .ready(tier: .medium) && hudEvents.count == 1 }

        controller.webViewWebContentProcessDidTerminate(first)
        XCTAssertEqual(controller.generation, 1)
        XCTAssertEqual(controller.state.phase, .loading)
        let second = try XCTUnwrap(controller.webView)
        XCTAssertFalse(second === first)
        controller.webViewWebContentProcessDidTerminate(first)   // the old view reporting late counts for nothing
        XCTAssertEqual(controller.generation, 1)

        waitUntil { controller.state.phase == .ready(tier: .medium) && hudEvents.count == 2 }
        XCTAssertEqual(controller.state.phase, .ready(tier: .medium))
        // The rebuilt page got Home's progress again after init.
        XCTAssertEqual(hudEvents, [.checkpointTap(id: "progress-120"), .checkpointTap(id: "progress-120")])
        controller.tearDown()
    }

    func testFallbackOnlyAfterTheRebuildBudgetAndTheNextReturnToTheFrontTriesAgain() throws {
        let page = try writePage(Self.livePage)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.patient,
                                             frameCache: frameCache())
        _ = controller.makeWebView()
        for _ in 0..<2 { controller.webViewWebContentProcessDidTerminate(try XCTUnwrap(controller.webView)) }
        XCTAssertEqual(controller.generation, 2)
        XCTAssertEqual(controller.state.phase, .loading)
        controller.webViewWebContentProcessDidTerminate(try XCTUnwrap(controller.webView))
        XCTAssertEqual(controller.state.phase, .fallback(.webContentTerminated))
        XCTAssertEqual(controller.generation, 2)

        controller.setVisible(sceneActive: false, onScreen: true)   // locked
        controller.setVisible(sceneActive: true, onScreen: true)    // back
        XCTAssertEqual(controller.generation, 3)
        waitUntil { controller.state.phase == .ready(tier: .medium) }
        XCTAssertEqual(controller.state.phase, .ready(tier: .medium))
        controller.tearDown()
    }

    func testBackInFrontAPageThatCannotDrawIsRebuilt() throws {
        // The page never runs animation frames, as one whose process froze while the phone slept.
        let page = try writePage("window.requestAnimationFrame = function () { return 0; };\n" + Self.livePage)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.wakeQuick,
                                             frameCache: frameCache())
        let first = controller.makeWebView()
        waitUntil { controller.state.phase == .ready(tier: .medium) }

        controller.setVisible(sceneActive: false, onScreen: true)
        controller.setVisible(sceneActive: true, onScreen: true)
        waitUntil { controller.generation == 1 && controller.state.phase == .ready(tier: .medium) }
        XCTAssertEqual(controller.generation, 1)
        XCTAssertFalse(controller.webView === first)
        XCTAssertEqual(controller.state.phase, .ready(tier: .medium))
        controller.tearDown()
    }

    func testBackInFrontAPageThatDrawsKeepsItsWebView() throws {
        let page = try writePage(Self.livePage)
        let controller = WorldHostController(initOptions: Self.options, pageURL: page, deadlines: Self.wakeTolerant,
                                             frameCache: frameCache())
        let webView = controller.makeWebView()
        // Animation frames run only in a window, as on the phone.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        webView.frame = window.bounds
        window.addSubview(webView)
        window.isHidden = false
        defer { window.isHidden = true }
        waitUntil { controller.state.phase == .ready(tier: .medium) }

        controller.setVisible(sceneActive: false, onScreen: true)
        controller.setVisible(sceneActive: true, onScreen: true)
        // Past the whole wake deadline: only the page's own frame can have stopped the rebuild.
        let end = Date().addingTimeInterval(Self.wakeTolerant.wakeFrame * 1.25)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(controller.generation, 0)
        XCTAssertTrue(controller.webView === webView)
        XCTAssertEqual(controller.state.phase, .ready(tier: .medium))
        controller.tearDown()
    }

    func testHostFrameDecodes() {
        XCTAssertEqual(WorldEvent.decode(#"{"type":"hostFrame"}"#), .hostFrame)
        XCTAssertEqual(WorldEvent.decode(["type": "hostFrame"]), .hostFrame)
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

    /// The first WKWebView launches a web content process, which took over 10 s on a loaded
    /// Mac: tests that aren't about a deadline wait this long, so a slow machine can't fail them.
    private static let patient = WorldHostDeadlines(load: 45, ready: 45, restore: 3)
    private static let wakeQuick = WorldHostDeadlines(load: 45, ready: 45, restore: 3, pauseSnapshot: 0.3, wakeFrame: 0.6)
    /// For a page that does draw: CI's simulator can hold a web view's frames back for over a second
    /// after it returns to the front (TestFlight run 38 failed on 0.6 s), so this test allows 4 s.
    private static let wakeTolerant = WorldHostDeadlines(load: 45, ready: 45, restore: 3, pauseSnapshot: 0.3, wakeFrame: 4)

    /// A world that says `ready` on `init`, echoes progress as a HUD event, and pauses, resumes and
    /// snapshots like the real one.
    private static let livePage = """
    window.TrackMeWorld = {
      init() { TrackMeHost.postMessage(JSON.stringify({type: 'ready', firstFrameMs: 10, tier: 'medium'})); },
      setProgress(o) { TrackMeHost.postMessage(JSON.stringify({type: 'checkpointTap', id: 'progress-' + o.minutes})); },
      setSeason() {}, setTime() {}, pause() {}, resume() {},
      snapshot() { return Promise.resolve(null); }
    };
    """

    /// Waits past every `patient` deadline; returns as soon as the condition holds.
    private func waitUntil(timeout: TimeInterval = 60, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition(), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testPauseSnapshotIsCappedAtTwiceThePointSize() {
        let phone = WorldHostController.snapshotPixelSize(points: CGSize(width: 393, height: 852), screenScale: 3)
        XCTAssertEqual(phone.width, 786)
        XCTAssertEqual(phone.height, 1704)
        let older = WorldHostController.snapshotPixelSize(points: CGSize(width: 375, height: 667), screenScale: 2)
        XCTAssertEqual(older.width, 750)
        XCTAssertEqual(older.height, 1334)
        let tablet = WorldHostController.snapshotPixelSize(points: CGSize(width: 1032, height: 1376), screenScale: 2)
        XCTAssertEqual(tablet.height, 2048, "long side capped")
        XCTAssertEqual(tablet.width, 1536, "aspect kept")
        let empty = WorldHostController.snapshotPixelSize(points: .zero, screenScale: 3)
        XCTAssertEqual(empty.width, 0)
    }

}
