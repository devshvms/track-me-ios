import CoreLocation
import Foundation
import Observation

/// TASK-468 (SCOPE_1.9.8 §14): the Live ride invitation a link opened, waiting for ContentView's
/// join sheet (Android's `pendingLiveRideInvite`). It stays while the rider signs in on Settings,
/// so the sheet comes back when they leave it, and goes when they join, watch or dismiss.
@Observable
final class LiveRideJoinRequest {
    static let shared = LiveRideJoinRequest()

    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let invite: LiveRideDeepLink
    }

    private(set) var pending: Pending?
    @ObservationIgnored private let report: (LiveRideTelemetryEvent) -> Void

    init(report: @escaping (LiveRideTelemetryEvent) -> Void = { TelemetryManager.shared.trackLiveRide($0) }) {
        self.report = report
    }

    func open(_ invite: LiveRideDeepLink) {
        pending = Pending(invite: invite)
    }

    func consume() {
        pending = nil
    }

    /// Routes an opened link: true when it was a Live ride invitation and is now pending. With
    /// Live ride off (`LiveRideAvailability`) nothing is taken, so today's handlers keep group and
    /// live-share links. An accepted link reports `live_ride_opened` {platform: app, has_invite},
    /// as Android's `handleLiveRideDeepLink` does once its link parses.
    @discardableResult
    func handle(_ url: URL, liveRideOn: Bool = LiveRideAvailability.isOn()) -> Bool {
        guard let invite = LiveRideRouting.invitation(for: url, liveRideOn: liveRideOn) else { return false }
        report(LiveRideTelemetry.opened(platform: .app, hasInvite: invite.canJoin))
        open(invite)
        return true
    }
}

/// TASK-468: asks for When In Use once, for a Live ride join, and waits for the answer, as
/// Android's join launches its permission request and joins with the result.
final class LiveRideLocationPrompt: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Void, Never>?

    func requestWhenInUse() async {
        guard manager.authorizationStatus == .notDetermined, waiting == nil else { return }
        await withCheckedContinuation { continuation in
            waiting = continuation
            manager.delegate = self
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            // The delegate also hears the current, still undecided status when it is set.
            guard status != .notDetermined else { return }
            self.waiting?.resume()
            self.waiting = nil
        }
    }
}
