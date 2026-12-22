import MapKit
import UIKit

/// The postcard's basemap (SCOPE_1.9.6 §4 "iOS E2E findings" 3): a snapshot of the card's map area
/// with **no route on it** (the renderer draws the trimmed line, so no untrimmed pixel can be baked in),
/// framed so the route lands in the layout's route box. Every position is then read back from
/// `Snapshot.point(for:)`; the frame is ours, the projection is MapKit's
/// (`EXPORT_SHARE_CONTRACTS.md` "Never re-derive the map projection"). The postcard twin of
/// `TemplateBackdrop`.
enum ShareCardBackdrop {
    /// Apple's mark in a snapshot is about 49 × 16 pt, 14 pt from the left and 11 pt from the bottom,
    /// at every frame size (`TemplateBackdrop`, measured on iOS 26.5). The TrackMe chip starts after
    /// this many frame points, so the mark stays visible beside it.
    static let attributionFramePoints: CGFloat = 72
    /// The route keeps this much air inside its box, as on the plain ground.
    static let routePadding: CGFloat = 48

    /// What the snapshot must cover, in frame points: the map area's size at the canvas's own pixel
    /// width, and the route box inside it. Pure, so the framing can be tested without MapKit.
    struct Frame: Equatable {
        let size: CGSize
        let routeBox: CGRect
    }

    static func frame(for content: ShareCardContent) -> Frame? {
        let layout = PostcardLayout(content)
        guard content.route != nil, let routeBox = layout.routeBox else { return nil }
        let unit = content.size.canvas.pixelSize.width / ShareCardRenderer.designWidth
        let area = layout.mapArea
        let box = routeBox.insetBy(dx: routePadding, dy: routePadding)
        return Frame(
            size: CGSize(width: (area.width * unit).rounded(), height: (area.height * unit).rounded()),
            routeBox: CGRect(x: (box.minX - area.minX) * unit, y: (box.minY - area.minY) * unit,
                             width: box.width * unit, height: box.height * unit)
        )
    }

    /// The `MKMapRect` that puts the route's bounds, centred and fitted on the tighter axis, into
    /// `frame.routeBox`. Nil for fewer than two points.
    static func mapRect(for points: [MKMapPoint], frame: Frame) -> MKMapRect? {
        guard points.count >= 2 else { return nil }
        let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
        let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
        let box = frame.routeBox
        let pixelsPerPoint = min(Double(box.width) / max(maxX - minX, 1), Double(box.height) / max(maxY - minY, 1))
        return MKMapRect(
            x: (minX + maxX) / 2 - Double(box.midX) / pixelsPerPoint,
            y: (minY + maxY) / 2 - Double(box.midY) / pixelsPerPoint,
            width: Double(frame.size.width) / pixelsPerPoint,
            height: Double(frame.size.height) / pixelsPerPoint
        )
    }

    /// Nil when the route is off or the snapshot can't be taken (offline): the card then keeps its
    /// plain ground, never a route drawn over a map it wasn't projected onto.
    @MainActor
    static func capture(content: ShareCardContent, widthPx: Int? = nil) async -> CardBackdrop? {
        guard let route = content.route, let frame = frame(for: content) else { return nil }
        let coordinates = (route.runs + route.joins).flatMap { $0 }
        let points = coordinates.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        guard let mapRect = mapRect(for: points, frame: frame) else { return nil }

        let options = MKMapSnapshotter.Options()
        options.mapRect = mapRect
        options.size = frame.size
        options.mapType = .mutedStandard
        options.pointOfInterestFilter = .excludingAll
        options.showsBuildings = false
        options.traitCollection = UITraitCollection { $0.userInterfaceStyle = .dark; $0.displayScale = 1 }
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }

        // Redrawn at exactly the card's map-area pixels at scale 1, whatever scale MapKit chose.
        let canvasWidth = content.size.canvas.pixelSize.width
        let k = CGFloat(widthPx ?? Int(canvasWidth)) / canvasWidth
        let output = CGSize(width: (frame.size.width * k).rounded(), height: (frame.size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: output, format: format).image { _ in
            snapshot.image.draw(in: CGRect(origin: .zero, size: output))
        }
        guard let cgImage = image.cgImage else { return nil }
        let sx = output.width / frame.size.width
        let sy = output.height / frame.size.height
        func place(_ line: [TemplateCoordinate]) -> [CGPoint] {
            line.map {
                let point = snapshot.point(for: CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude))
                return CGPoint(x: point.x * sx, y: point.y * sy)
            }
        }
        return CardBackdrop(image: cgImage, runs: route.runs.map(place), joins: route.joins.map(place),
                            attributionWidth: attributionFramePoints * sx)
    }
}
