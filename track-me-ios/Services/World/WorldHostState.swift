import Foundation

// TASK-456 (1.9.8 spike, draft only): what the iOS World host shows, driven by bridge events
// and page-load outcomes. SCOPE_1.9.8 §3: any WebGL or bridge failure shows the 2.5D world
// with the same HUD; never a blank or a crash.

/// Why the host left the 3D world. Host-side reasons; TASK-461 maps them to the
/// `world_fallback_shown` telemetry enum.
enum WorldFallbackReason: Equatable {
    /// The world posted `error {code}`, e.g. "no_webgl".
    case worldError(code: String)
    /// The bundled world page is missing, failed to load, or didn't finish before the load deadline.
    case loadFailed
    /// No `ready` arrived within the ready deadline after the page loaded.
    case readyTimeout
    /// `contextLost` without `contextRestored` before the restore deadline.
    case contextNotRestored
    /// The WebContent process died.
    case webContentTerminated
    /// A host → world call threw in the page (module missing or broken).
    case bridgeCallFailed
}

enum WorldHostPhase: Equatable {
    /// Page loading or waiting for `ready`.
    case loading
    case ready(tier: WorldTier)
    /// Context lost; the world is trying to restore it.
    case restoring(tier: WorldTier)
    /// 2.5D fallback. Sticky while the app stays in front, so the screen never flips back and
    /// forth; the next return to the front tries the 3D world again (build 142, as Android #118).
    case fallback(WorldFallbackReason)
}

/// Deadlines the host arms while waiting. Tunable; not in the spec yet (see the PR).
/// While the host waits, Home already shows the cached frame or the 2.5D world, so these only
/// catch a world that is never coming: they sit well above §5's 2.5 s warm budget, since a cold
/// start also launches the web content and GPU processes.
struct WorldHostDeadlines: Equatable {
    /// From creating the web view to the page finishing its load.
    var load: TimeInterval = 10
    /// From the page finishing its load to `ready`.
    var ready: TimeInterval = 8
    var restore: TimeInterval = 3
    /// How long the snapshot for the next first paint may hold back `pause`.
    var pauseSnapshot: TimeInterval = 1
    /// Back in front, how long the page has to answer `hostFrame` before the web view is rebuilt
    /// (Product 28 Dec: the World must be back within 5 s of waking the phone). Android's is 2 s.
    var wakeFrame: TimeInterval = 2
    /// Fresh web views tried after a host-side failure before the fallback shows (Android: 2).
    var maxRebuilds = 2
}

struct WorldHostState: Equatable {
    private(set) var phase: WorldHostPhase = .loading
    private(set) var firstFrameMs: Int?
    private(set) var lastFpsMedian: Double?

    var isShowingFallback: Bool {
        if case .fallback = phase { return true }
        return false
    }

    /// Applies a world → host event. `checkpointTap` and `crossed` don't change the phase;
    /// the HUD handles them.
    mutating func apply(_ event: WorldEvent) {
        guard !isShowingFallback else { return }
        switch event {
        case .ready(let ms, let tier):
            if case .loading = phase {
                firstFrameMs = ms
                phase = .ready(tier: tier)
            }
        case .tier(let tier, let fps, _):
            lastFpsMedian = fps
            switch phase {
            case .ready: phase = .ready(tier: tier)
            case .restoring: phase = .restoring(tier: tier)
            case .loading, .fallback: break
            }
        case .contextLost:
            if case .ready(let tier) = phase { phase = .restoring(tier: tier) }
        case .contextRestored:
            if case .restoring(let tier) = phase { phase = .ready(tier: tier) }
        case .error(let code):
            phase = .fallback(.worldError(code: code))
        case .checkpointTap, .crossed, .hostFrame:
            break
        }
    }

    /// The ready deadline passed. Falls back only if the world still hasn't said `ready`.
    mutating func readyDeadlinePassed() {
        if case .loading = phase { phase = .fallback(.readyTimeout) }
    }

    /// The restore deadline passed. Falls back only if the context is still lost.
    mutating func restoreDeadlinePassed() {
        if case .restoring = phase { phase = .fallback(.contextNotRestored) }
    }

    /// A host-side failure: page load, WebContent process, or a call that threw.
    mutating func fail(_ reason: WorldFallbackReason) {
        guard !isShowingFallback else { return }
        phase = .fallback(reason)
    }

    /// A fresh web view replaces the old one: the new page loads and must say `ready` again.
    mutating func rebuild() {
        phase = .loading
    }
}

/// Whether the world should be rendering. The world renders nothing while paused (SCOPE_1.9.8 §3,
/// render on demand), so the host pauses it whenever the World isn't on screen: the app is in the
/// background or inactive, or another screen covers Home.
struct WorldVisibility: Equatable {
    private(set) var isPaused = false

    /// Returns the call to send, or nil when nothing changed (calls are idempotent, but repeating
    /// them on every phase tick is noise).
    mutating func update(sceneActive: Bool, onScreen: Bool) -> WorldCommand? {
        let shouldPause = !(sceneActive && onScreen)
        guard shouldPause != isPaused else { return nil }
        isPaused = shouldPause
        return shouldPause ? .pause : .resume
    }
}
