import CoreLocation
import MapKit

// TASK-474 (SCOPE_1.9.8 §14.1, shvm 26 Dec 10:59 and 11:08): the live map's GPS button.
// Watching: A the person you watch → B you → C both, zoomed out to fit → A.
// Riding in a group: A you / B the group within 3 km, switching every 5 s.
// The watcher's location stays on the device: it only moves this camera.

/// The watch view's three views. Raw values are the telemetry's `view` ("a", "b", "c").
enum LiveWatchView: String, Equatable, CaseIterable, Sendable {
    case host = "a"
    case you = "b"
    case both = "c"
}

/// What the OS said about location, as the GPS button needs it.
enum LiveWatchLocationAccess: Equatable, Sendable {
    case notAsked
    case allowed
    case denied

    init(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: self = .allowed
        case .denied, .restricted: self = .denied
        case .notDetermined: self = .notAsked
        @unknown default: self = .denied
        }
    }

    /// Telemetry's `permission`.
    var telemetryValue: String {
        switch self {
        case .notAsked: return "not_asked"
        case .allowed: return "granted"
        case .denied: return "denied"
        }
    }
}

enum LiveWatchCamera {
    /// The view after a tap, once location is known. Without it, only A: the button re-centres
    /// on the host.
    static func next(after view: LiveWatchView, access: LiveWatchLocationAccess) -> LiveWatchView {
        guard access == .allowed else { return .host }
        switch view {
        case .host: return .you
        case .you: return .both
        case .both: return .host
        }
    }

    /// A tap on A with location never asked about asks first (the OS prompt), then moves on.
    static func needsPermissionPrompt(from view: LiveWatchView, access: LiveWatchLocationAccess) -> Bool {
        view == .host && access == .notAsked
    }

    /// The screen-reader label names the view the next tap shows.
    static func accessibilityLabel(current: LiveWatchView, access: LiveWatchLocationAccess,
                                   hostName: String?, localeCode: String? = nil) -> String {
        let upcoming: LiveWatchView = access == .denied ? .host : next(after: current, access: .allowed)
        switch upcoming {
        case .you:
            return LocalizationHelper.localized("liveWatchLocateYou", localeCode: localeCode)
        case .both:
            return LocalizationHelper.localized("liveWatchLocateEveryone", localeCode: localeCode)
        case .host:
            if let name = hostName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return String(format: LocalizationHelper.localized("liveWatchLocateHost", localeCode: localeCode), name)
            }
            return LocalizationHelper.localized("liveWatchLocateHostNoName", localeCode: localeCode)
        }
    }

    /// Where the camera goes for a view. Nil leaves it where it is (no fix yet).
    /// C's extra width for the "You" pill drawn to the right of the dot.
    static let youLabelRoom = 1.4

    static func region(for view: LiveWatchView, host: CLLocationCoordinate2D?,
                       you: CLLocationCoordinate2D?) -> MKCoordinateRegion? {
        switch view {
        case .host: return host.map(LiveMapRegion.follow)
        case .you: return you.map(LiveMapRegion.follow)
        case .both:
            let points = [host, you].compactMap { $0 }
            guard points.count == 2 else { return points.first.map(LiveMapRegion.follow) }
            // Wider than the plain fit, so the "You" pill beside the dot stays on screen (WatchAll).
            var region = LiveMapRegion.fit(points)
            region.span.longitudeDelta *= youLabelRoom
            return region
        }
    }
}

/// The group ride camera's two views.
enum LiveRideGroupView: String, Equatable, Sendable {
    case you
    case group

    var other: LiveRideGroupView { self == .you ? .group : .you }
}

enum LiveRideGroupCamera {
    static let switchInterval: TimeInterval = 5
    static let groupRadiusMeters: CLLocationDistance = 3_000

    /// Riders within 3 km of you; anyone farther stays off screen.
    static func ridersInRange(you: CLLocationCoordinate2D,
                              riders: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        let here = CLLocation(latitude: you.latitude, longitude: you.longitude)
        return riders.filter { rider in
            CLLocationCoordinate2DIsValid(rider)
                && here.distance(from: CLLocation(latitude: rider.latitude, longitude: rider.longitude)) <= groupRadiusMeters
        }
    }

    /// No one within 3 km: B equals A, so the camera stays on you.
    static func hasGroupView(you: CLLocationCoordinate2D?, riders: [CLLocationCoordinate2D]) -> Bool {
        guard let you else { return false }
        return !ridersInRange(you: you, riders: riders).isEmpty
    }

    /// The view the camera should show now. Auto-switching flips it every 5 s; a GPS tap flips it
    /// at once; with no group in range it is always A.
    static func resolved(_ view: LiveRideGroupView, you: CLLocationCoordinate2D?,
                         riders: [CLLocationCoordinate2D]) -> LiveRideGroupView {
        hasGroupView(you: you, riders: riders) ? view : .you
    }

    /// B's region: you and every rider within 3 km. Nil when there is no group view.
    static func groupRegion(you: CLLocationCoordinate2D, riders: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let near = ridersInRange(you: you, riders: riders)
        guard !near.isEmpty else { return nil }
        return LiveMapRegion.fit([you] + near)
    }

    /// The GPS button's screen-reader label names the view a tap shows (strings 11:13).
    static func accessibilityLabel(current: LiveRideGroupView, localeCode: String? = nil) -> String {
        LocalizationHelper.localized(current == .you ? "liveRideShowGroup" : "liveWatchLocateYou", localeCode: localeCode)
    }
}

enum LiveMapRegion {
    /// Following one point at the watch view's street zoom.
    static func follow(_ point: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: point, span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))
    }

    /// Every point in view with a margin, never closer than street zoom.
    static func fit(_ points: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        guard let first = points.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(), span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012))
        }
        var minLat = first.latitude, maxLat = first.latitude
        var minLng = first.longitude, maxLng = first.longitude
        for p in points {
            minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude)
            minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.012, (maxLat - minLat) * 1.5),
                                    longitudeDelta: max(0.012, (maxLng - minLng) * 1.5))
        return MKCoordinateRegion(center: center, span: span)
    }
}
