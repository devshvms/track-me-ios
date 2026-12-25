import MapKit
import UIKit

/// Takes the recap's map keyframes with MapKit's snapshotter (SCOPE_1.9.8 §13): each shot frames
/// its routes like Android's `newLatLngBounds` with 12% padding, then tilts the camera to 45°
/// keeping its distance. Routes are projected by the snapshot itself, so the pitch needs no maths.
enum RecapMapSnapshotter {
    struct Shot {
        let image: UIImage
        let routes: [Int: [CGPoint]]
        let seconds: Double
    }

    enum SnapshotError: Error { case noCoordinates }

    /// `pixels` is the snapshot's size in pixels (720×1280 for the gate); `pitch` in degrees.
    static func snapshot(framing coordinates: [CLLocationCoordinate2D],
                         routes: [Int: [CLLocationCoordinate2D]],
                         pixels: CGSize,
                         pitch: CGFloat = 45) async throws -> Shot {
        guard !coordinates.isEmpty else { throw SnapshotError.noCoordinates }
        let start = Date()
        let options = MKMapSnapshotter.Options()
        options.size = pixels
        options.scale = 1
        options.mapType = .standard
        options.pointOfInterestFilter = .excludingAll
        options.camera = camera(framing: coordinates, size: pixels, pitch: pitch)
        let snapshot = try await MKMapSnapshotter(options: options).start()
        let projected = routes.mapValues { route in route.map { snapshot.point(for: $0) } }
        return Shot(image: snapshot.image, routes: projected, seconds: Date().timeIntervalSince(start))
    }

    /// The camera an `MKMapView` of `size` settles on when shown `coordinates` with 12% padding,
    /// tilted to `pitch` at the same distance.
    static func camera(framing coordinates: [CLLocationCoordinate2D], size: CGSize, pitch: CGFloat) -> MKMapCamera {
        let rect = coordinates.reduce(MKMapRect.null) { rect, c in
            rect.union(MKMapRect(origin: MKMapPoint(c), size: MKMapSize(width: 0, height: 0)))
        }
        let mapView = MKMapView(frame: CGRect(origin: .zero, size: size))
        let pad = size.width * 0.12
        mapView.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad), animated: false)
        let camera = mapView.camera.copy() as! MKMapCamera
        camera.pitch = pitch
        camera.heading = 0
        return camera
    }
}
