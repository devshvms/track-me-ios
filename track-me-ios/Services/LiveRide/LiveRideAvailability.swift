import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): whether Live ride is on in this build.
///
/// `rx_live_ride` is one key in the `config/feature_flags` document both apps read. iOS kept
/// today's Live share and Groups whatever the flag said until its share sheet, join sheet and
/// Home entry points landed (#64), so the flag could never take away a working path on iOS or
/// swallow a group link. They have, so `iosScreensReady` is on and the flag alone decides; it
/// stays as the one place to hold iOS back again.
enum LiveRideAvailability {
    static let iosScreensReady = true

    static func isOn(flagOn: Bool, screensReady: Bool = iosScreensReady) -> Bool {
        flagOn && screensReady
    }

    static func isOn(flags: FeatureFlagsManager = .shared) -> Bool {
        isOn(flagOn: flags.isEnabled(.rxLiveRide))
    }
}

/// Which handler an opened link goes to (§14), as Android's `handleLiveRideDeepLink`.
enum LiveRideRouting {
    /// The Live ride invitation a link opens, or nil to leave it to today's handlers:
    /// - Live ride off: nil, so group links still open Community and live-share links the viewer.
    /// - Trusted watcher add-links: nil always; they keep their own flow.
    /// - Otherwise a Live ride link, a live-share session link or a legacy group invite (`/g/#…`,
    ///   `trackme://group?t=…`), as `LiveRideLink.parse` reads them.
    static func invitation(for url: URL, liveRideOn: Bool) -> LiveRideDeepLink? {
        guard liveRideOn, TrustedWatchersManager.parseWatcherInviteLink(url) == nil else { return nil }
        return LiveRideLink.parse(urlString: url.absoluteString)
    }
}
