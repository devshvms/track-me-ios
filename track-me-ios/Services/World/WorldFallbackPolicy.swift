import Foundation

// TASK-456 + TASK-461 (SCOPE_1.9.8 §3, §7): when the World shows the 2.5D frame instead of the
// 3D world, and the `world_fallback_shown` reason it reports, as Android #84's `WorldSurface`.
nonisolated enum WorldFallbackPolicy {
    /// Reduce Motion and Low Power Mode show the frame without starting the 3D world at all
    /// (§3: "weak devices, WebGL failure, battery saver and reduce motion"). Reduce Motion wins.
    static func hostReason(reduceMotion: Bool, lowPower: Bool) -> String? {
        if reduceMotion { return "reduce_motion" }
        if lowPower { return "battery" }
        return nil
    }

    /// As above, unless the rider chose "Show 3D" for this screen (Product 28 Dec, as Android #118).
    static func hostReason(reduceMotion: Bool, lowPower: Bool, forceLive3D: Bool) -> String? {
        forceLive3D ? nil : hostReason(reduceMotion: reduceMotion, lowPower: lowPower)
    }

    /// The string key of the line over a World a setting paused, with its "Show 3D"; nil otherwise.
    static func pausedLineKey(host: String?) -> String? {
        switch host {
        case "battery": return "worldPausedBattery"
        case "reduce_motion": return "worldPausedMotion"
        default: return nil
        }
    }

    /// The reason the World shows the frame now, or nil while the 3D world is up or loading.
    static func shownReason(host: String?, phase: WorldHostPhase) -> String? {
        if let host { return host }
        if case .fallback(let reason) = phase { return reason.telemetryReason }
        return nil
    }

    static func shownEvent(_ reason: String) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "world_fallback_shown", properties: ["reason": reason])
    }

    /// `world_quality_changed {from, to, reason}` (§7): the live world changed tier because its
    /// frame rate dropped, as Android reports it. Nothing before `ready`, on the fallback, or for
    /// a tier event that doesn't change the tier.
    static func qualityChanged(from: WorldTier?, to: WorldTier, reason: String) -> HomeViewTelemetryEvent? {
        guard let from, from != to, reason == "low_fps" else { return nil }
        return HomeViewTelemetryEvent(name: "world_quality_changed",
                                      properties: ["from": from.rawValue, "to": to.rawValue, "reason": reason])
    }
}

extension WorldHostPhase {
    /// The tier the 3D world is drawing at, while it is up.
    nonisolated var liveTier: WorldTier? {
        switch self {
        case .ready(let tier), .restoring(let tier): return tier
        case .loading, .fallback: return nil
        }
    }
}

extension WorldFallbackReason {
    /// §7's enum (no_webgl | low_fps | context_lost | battery | reduce_motion). As on Android, a
    /// page or render failure of any kind reads as no_webgl, and a lost context that never came
    /// back as context_lost. low_fps is the world's own tier drop, not a fallback.
    nonisolated var telemetryReason: String {
        switch self {
        case .contextNotRestored: return "context_lost"
        case .worldError, .loadFailed, .readyTimeout, .webContentTerminated, .bridgeCallFailed: return "no_webgl"
        }
    }
}
