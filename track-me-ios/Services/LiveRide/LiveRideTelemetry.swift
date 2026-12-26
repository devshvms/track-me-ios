import Foundation

/// Live ride's events (SCOPE_1.9.8 §14 Telemetry): enums and count buckets only, no locations.
/// Same names, keys and values as Android's `AnalyticsManager.trackLiveRide*` (#88), with
/// `platform` "ios" where Android sends "android". `TelemetryManager.trackLiveRide` sends them
/// only with the analytics switch on.
nonisolated struct LiveRideTelemetryEvent: Equatable {
    let name: String
    let properties: [String: AnyHashable]
}

nonisolated enum LiveRideTelemetry {
    private static let platform = "ios"

    static func started(source: LiveRideStartSource) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_ride_started", properties: ["platform": platform, "source": source.rawValue])
    }

    static func linkShared(target: LiveRideLinkShareTarget, counts: LiveRideCounts = LiveRideCounts()) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_ride_link_shared",
                               properties: buckets(counts).merging(["platform": platform, "target": target.rawValue]) { $1 })
    }

    /// `platform` here is where the link was opened (app or web), as on Android.
    static func opened(platform: LiveRideOpenPlatform = .app, hasInvite: Bool) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_ride_opened", properties: ["platform": platform.rawValue, "has_invite": hasInvite])
    }

    static func joined(activity: LiveRideActivity, counts: LiveRideCounts = LiveRideCounts()) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_ride_joined",
                               properties: buckets(counts).merging(["platform": platform, "activity": activity.wireValue]) { $1 })
    }

    static func left(reason: LiveRideLeaveReason, counts: LiveRideCounts = LiveRideCounts()) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_ride_left",
                               properties: buckets(counts).merging(["platform": platform, "reason": reason.rawValue]) { $1 })
    }

    /// TASK-474 (§14.1): a tap on the watch view's GPS button. The view shown (a/b/c) and the
    /// permission result only; never a location.
    static func watchLocate(view: LiveWatchView, access: LiveWatchLocationAccess) -> LiveRideTelemetryEvent {
        LiveRideTelemetryEvent(name: "live_watch_locate",
                               properties: ["view": view.rawValue, "permission": access.telemetryValue])
    }

    private static func buckets(_ counts: LiveRideCounts) -> [String: AnyHashable] {
        ["riders_bucket": LiveRideLimits.countBucket(counts.riders),
         "watchers_bucket": LiveRideLimits.countBucket(counts.watchers)]
    }
}
