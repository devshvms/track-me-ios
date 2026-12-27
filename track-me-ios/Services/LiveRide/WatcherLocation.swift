@preconcurrency import CoreLocation
import Observation

/// TASK-474 (SCOPE_1.9.8 §14.1): the watcher's own location, for the watch view's B (you) and
/// C (both) views. It only moves that map's camera and draws "You": it is never sent, stored or
/// logged, and it runs only while B or C shows.
@MainActor
@Observable
final class WatcherLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    private(set) var access: LiveWatchLocationAccess
    private(set) var coordinate: CLLocationCoordinate2D?
    /// Bumped on each fix, so views can react to a new position.
    private(set) var fixCount = 0

    @ObservationIgnored private let manager: CLLocationManager
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var accessWaiters: [CheckedContinuation<LiveWatchLocationAccess, Never>] = []

    override init() {
        let manager = CLLocationManager()
        self.manager = manager
        self.access = LiveWatchLocationAccess(manager.authorizationStatus)
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
    }

    /// Shows the OS prompt when location was never asked about; returns the answer.
    func requestAccess() async -> LiveWatchLocationAccess {
        guard access == .notAsked else { return access }
        return await withCheckedContinuation { continuation in
            accessWaiters.append(continuation)
            manager.requestWhenInUseAuthorization()
        }
    }

    func start() {
        guard access == .allowed, !isRunning else { return }
        isRunning = true
        manager.startUpdatingLocation()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        manager.stopUpdatingLocation()
        coordinate = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRunning, let location = locations.last, location.horizontalAccuracy >= 0 else { return }
        coordinate = location.coordinate
        fixCount &+= 1
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        access = LiveWatchLocationAccess(manager.authorizationStatus)
        if access != .allowed { stop() }
        guard access != .notAsked else { return }
        let waiters = accessWaiters
        accessWaiters.removeAll()
        waiters.forEach { $0.resume(returning: access) }
    }
}
