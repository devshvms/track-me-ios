import Foundation
import Observation
import UIKit
import WebKit

// TASK-456 (1.9.8 spike, draft only): owns the WKWebView that runs the bundled World module,
// speaks the SCOPE_1.9.8 §4 bridge, and drives `WorldHostState`. No network: the page and its
// script come from the app bundle (TASK-454 ships `world/world.html` + `world.bundle.js`).

enum WorldAssets {
    /// A `world/` folder reference, or the bundle root (synchronized groups flatten resources).
    static func pageURL(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: "world", withExtension: "html", subdirectory: "world")
            ?? bundle.url(forResource: "world", withExtension: "html")
    }
}

@Observable
final class WorldHostController: NSObject {
    private(set) var state = WorldHostState()
    /// The frame saved at the last pause in this language: Home's first paint until `ready`.
    private(set) var cachedFrame: UIImage?
    /// `checkpointTap` and `crossed` for the HUD. Set by the screen that hosts the world.
    @ObservationIgnored var onWorldEvent: ((WorldEvent) -> Void)?
    /// The World's own telemetry (`world_quality_changed`); Home sends it to analytics.
    @ObservationIgnored var onTelemetry: ((HomeViewTelemetryEvent) -> Void)?

    @ObservationIgnored private let initOptions: WorldInitOptions
    @ObservationIgnored private let deadlines: WorldHostDeadlines
    @ObservationIgnored private let pageURL: URL?
    @ObservationIgnored private(set) var webView: WKWebView?
    @ObservationIgnored private var pageLoaded = false
    @ObservationIgnored private var pending: [WorldCommand] = []
    @ObservationIgnored private var loadDeadline: Task<Void, Never>?
    @ObservationIgnored private var readyDeadline: Task<Void, Never>?
    @ObservationIgnored private var restoreDeadline: Task<Void, Never>?
    @ObservationIgnored private var visibility = WorldVisibility()
    @ObservationIgnored private let frameCache: WorldFrameCache
    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    /// Bumps each time a fresh web view replaces the old one, so `WorldHostView` swaps it in.
    private(set) var generation = 0
    /// Fresh web views tried since the app last came to the front (`deadlines.maxRebuilds`).
    @ObservationIgnored private var rebuilds = 0
    @ObservationIgnored private var wakeDeadline: Task<Void, Never>?
    /// Home's latest world state, replayed into a rebuilt page after `init`.
    @ObservationIgnored private var latestState: [String: WorldCommand] = [:]

    init(initOptions: WorldInitOptions, pageURL: URL? = WorldAssets.pageURL(), deadlines: WorldHostDeadlines = .init(),
         frameCache: WorldFrameCache = WorldFrameCache()) {
        self.initOptions = initOptions
        self.pageURL = pageURL
        self.deadlines = deadlines
        self.frameCache = frameCache
        // A small file read, synchronous on purpose: it is the first paint.
        cachedFrame = frameCache.load(lang: initOptions.lang)
        super.init()
    }

    /// True once the 3D world may show: `ready` has arrived, so `init` (language, progress,
    /// season) reached it. Until then the cached frame or the 2.5D image shows.
    var showsLiveWorld: Bool {
        switch state.phase {
        case .ready, .restoring: return true
        case .loading, .fallback: return false
        }
    }

    /// Creates the web view and starts loading the world. Falls back at once if the page is missing.
    func makeWebView() -> WKWebView {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(WeakScriptMessageHandler(self), name: WorldBridge.messageHandlerName)
        configuration.userContentController.addUserScript(
            WKUserScript(source: WorldBridge.hostShimSource, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG
        webView.isInspectable = true
        #endif
        self.webView = webView

        guard let pageURL else {
            state.fail(.loadFailed)
            return webView
        }
        // The ready deadline starts once the page has loaded: a cold start spends seconds
        // launching the web content and GPU processes, and that isn't the world failing.
        armLoadDeadline()
        webView.loadFileURL(pageURL, allowingReadAccessTo: pageURL.deletingLastPathComponent())
        return webView
    }

    /// Sends a host → world call. Calls made before the page loads wait and go out after `init`.
    func send(_ command: WorldCommand) {
        switch command {
        case .setProgress, .setSeason, .setTime: latestState[command.functionName] = command
        default: break
        }
        guard !state.isShowingFallback else { return }
        guard pageLoaded, let webView else {
            pending.append(command)
            return
        }
        let script: String
        do {
            script = try command.javaScript()
        } catch {
            state.fail(.bridgeCallFailed)
            return
        }
        // An async body that returns null: a call that returns a Promise or an object isn't an
        // error, but one that throws (module missing or broken) is.
        // A call into a page whose process died (the phone slept) fails too: try a fresh one.
        webView.callAsyncJavaScript("\(script); return null;", arguments: [:], in: nil, in: .page) { [weak self, weak webView] result in
            guard case .failure = result, let self, let webView, webView === self.webView else { return }
            self.recover(.bridgeCallFailed)
        }
    }

    /// Pauses or resumes the world as the app and the screen come and go.
    func setVisible(sceneActive: Bool, onScreen: Bool) {
        guard let command = visibility.update(sceneActive: sceneActive, onScreen: onScreen) else { return }
        pauseTask?.cancel()
        wakeDeadline?.cancel()
        if command == .resume {
            // Back in front (Product 28 Dec, build 142): a fresh budget, as Android's ON_START, a
            // fallback tries the 3D world again, and a live page must prove it still draws.
            rebuilds = 0
            if state.isShowingFallback {
                rebuild()
            } else {
                send(.resume)
                confirmFrame()
            }
            return
        }
        guard showsLiveWorld, let webView else {
            send(command)
            return
        }
        // Keep the frame on screen now for the next first paint, then pause: a paused world may
        // not draw a fresh frame for the snapshot.
        let (width, height) = Self.snapshotPixelSize(
            points: webView.bounds.size,
            screenScale: webView.window?.screen.scale ?? webView.traitCollection.displayScale
        )
        let lang = initOptions.lang
        pauseTask = Task { [weak self] in
            if width > 0, height > 0, let self,
               let dataURL = await self.snapshot(width: width, height: height, within: self.deadlines.pauseSnapshot) {
                self.frameCache.save(dataURL: dataURL, lang: lang)
            }
            guard !Task.isCancelled else { return }
            self?.send(.pause)
        }
    }

    /// The cached first frame's pixel size: at most 2× (the world's own high tier draws at 2×,
    /// so 3× only adds PNG bytes) and at most `maxSnapshotSide` on the long side, aspect kept.
    nonisolated static let maxSnapshotSide: CGFloat = 2048

    nonisolated static func snapshotPixelSize(points: CGSize, screenScale: CGFloat) -> (width: Int, height: Int) {
        guard points.width > 0, points.height > 0 else { return (0, 0) }
        var scale = min(max(screenScale, 1), 2)
        let longSide = max(points.width, points.height)
        if longSide * scale > maxSnapshotSide { scale = maxSnapshotSide / longSide }
        return (Int((points.width * scale).rounded()), Int((points.height * scale).rounded()))
    }

    /// Asks the world for a snapshot. With `checkpoint`, the world frames that place for a
    /// postcard and then restores its camera. Returns a data URL, or nil on any failure.
    func snapshot(width: Int, height: Int, checkpoint: String? = nil) async -> String? {
        let command = WorldCommand.snapshot(width: width, height: height, checkpoint: checkpoint)
        guard pageLoaded, !state.isShowingFallback, let webView, let script = try? command.javaScript() else { return nil }
        let result = try? await webView.callAsyncJavaScript("return await \(script)", contentWorld: .page)
        return result as? String
    }

    /// `snapshot`, giving up after `seconds` so a world that never answers can't hold the pause.
    func snapshot(width: Int, height: Int, checkpoint: String? = nil, within seconds: TimeInterval) async -> String? {
        let once = OnceFlag()
        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            func finish(_ value: String?) {
                if once.claim() { continuation.resume(returning: value) }
            }
            Task { @MainActor in finish(await self.snapshot(width: width, height: height, checkpoint: checkpoint)) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                finish(nil)
            }
        }
    }

    func tearDown() {
        pauseTask?.cancel()
        stopTimers()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: WorldBridge.messageHandlerName)
        webView?.navigationDelegate = nil
        webView = nil
    }

    // MARK: Internals

    func receive(_ body: Any) {
        guard let event = WorldEvent.decode(body) else { return }
        let wasRestoring: Bool = { if case .restoring = state.phase { return true }; return false }()
        let tierBefore = state.phase.liveTier
        state.apply(event)
        if case .tier(let tier, _, let reason) = event,
           let quality = WorldFallbackPolicy.qualityChanged(from: tierBefore, to: tier, reason: reason) {
            onTelemetry?(quality)
        }
        switch (event, state.phase) {
        case (.ready, _):
            loadDeadline?.cancel()
            readyDeadline?.cancel()
        case (.contextLost, .restoring) where !wasRestoring:
            armRestoreDeadline()
        case (.contextRestored, .ready):
            restoreDeadline?.cancel()
        case (.hostFrame, _):
            wakeDeadline?.cancel()
        case (.checkpointTap, _), (.crossed, _):
            onWorldEvent?(event)
        default:
            break
        }
        if state.isShowingFallback { stopTimers() }
    }

    private func pageDidLoad() {
        pageLoaded = true
        loadDeadline?.cancel()
        armReadyDeadline()
        let queued = pending
        pending = []
        send(.initialize(initOptions))
        queued.forEach(send)
    }

    /// A page that never finishes loading falls back like one that fails to load.
    private func armLoadDeadline() {
        loadDeadline?.cancel()
        let seconds = deadlines.load
        loadDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.pageLoaded else { return }
            self.recover(.loadFailed)
        }
    }

    private func armReadyDeadline() {
        readyDeadline?.cancel()
        let seconds = deadlines.ready
        readyDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, case .loading = self.state.phase else { return }
            if self.canRebuild { self.rebuildAfterFailure() } else { self.state.readyDeadlinePassed() }
        }
    }

    private func armRestoreDeadline() {
        restoreDeadline?.cancel()
        let seconds = deadlines.restore
        restoreDeadline = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, case .restoring = self.state.phase else { return }
            if self.canRebuild { self.rebuildAfterFailure() } else { self.state.restoreDeadlinePassed() }
        }
    }

    private func stopTimers() {
        loadDeadline?.cancel()
        readyDeadline?.cancel()
        restoreDeadline?.cancel()
        wakeDeadline?.cancel()
    }

    // MARK: Recovery (build 142: World after sleep; Android #118/#120)

    /// Asks a live page for a fresh frame. One that doesn't answer in time, because its web content
    /// process died or froze while the phone slept, gets a fresh web view.
    private func confirmFrame() {
        guard pageLoaded, showsLiveWorld, let webView else { return }
        webView.evaluateJavaScript(WorldBridge.confirmFrameSource, completionHandler: nil)
        let seconds = deadlines.wakeFrame
        wakeDeadline = Task { [weak self, weak webView] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self, let webView, webView === self.webView else { return }
            self.recover(.webContentTerminated)
        }
    }

    private var canRebuild: Bool { rebuilds < deadlines.maxRebuilds }

    /// A host-side failure: a fresh web view while the budget lasts, then the fallback.
    private func recover(_ reason: WorldFallbackReason) {
        guard !state.isShowingFallback else { return }
        if canRebuild {
            rebuildAfterFailure()
        } else {
            state.fail(reason)
            stopTimers()
        }
    }

    private func rebuildAfterFailure() {
        rebuilds += 1
        rebuild()
    }

    /// Replaces the web view with a fresh one that loads the world again: `init`, then Home's
    /// latest progress, season and time, paused if Home is away. `WorldHostView` shows the new view
    /// once `generation` changes; until `ready`, the cached frame or the 2.5D world shows.
    private func rebuild() {
        pauseTask?.cancel()
        stopTimers()
        if let old = webView {
            old.configuration.userContentController.removeScriptMessageHandler(forName: WorldBridge.messageHandlerName)
            old.navigationDelegate = nil
            old.stopLoading()
        }
        webView = nil
        pageLoaded = false
        pending = ["setProgress", "setSeason", "setTime"].compactMap { latestState[$0] }
        if visibility.isPaused { pending.append(.pause) }
        state.rebuild()
        generation += 1
        _ = makeWebView()
    }
}

extension WorldHostController: WKNavigationDelegate {
    // Only the current web view counts: one replaced by a rebuild may still report.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        pageDidLoad()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        recover(.loadFailed)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        recover(.loadFailed)
    }

    /// iOS kills a backgrounded app's web content process to save memory: rebuild, don't fall back.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        recover(.webContentTerminated)
    }

    /// The world never navigates: only the bundled page itself may load.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let pageURL else { return .cancel }
        return url.isFileURL && url.standardizedFileURL.path == pageURL.standardizedFileURL.path ? .allow : .cancel
    }
}

/// True for the first caller only, from any isolation: resumes a continuation exactly once.
private nonisolated final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}

/// `WKUserContentController` retains its handlers; this keeps it from retaining the controller.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WorldHostController?

    init(_ target: WorldHostController) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.receive(message.body)
    }
}
