import MapKit
import XCTest
@testable import track_me_ios

/// SCOPE_1.9.6 §4 "iOS E2E findings" 3: the postcard's basemap frames the route inside the layout's
/// route box, so the route lands where the plain-ground card would put it and never under the footer.
final class ShareCardBackdropTests: XCTestCase {

    private let loop: [TemplateCoordinate] = (0..<120).map { i in
        let t = Double(i) / 119 * 2 * Double.pi
        return TemplateCoordinate(latitude: 12.97 + 0.012 * sin(t), longitude: 77.59 + 0.02 * cos(t))
    }

    private func content(size: ShareCardSize = .square, route: Bool = true, badge: Bool = true) -> ShareCardContent {
        let facts = ShareCardFacts(
            title: "Evening ride",
            figures: [.distance: ShareCardFigure(label: "Distance", value: "8.4 km")],
            route: ShareCardRoute(runs: [loop], joins: [], runIntensities: nil, fastestSegment: nil, endsTrimmed: true),
            placeStart: nil, placeFinish: nil,
            dateLine: "Tue 22 Dec",
            badges: [ShareCardBadge(key: "longest_distance", headline: "Longest ride", subline: nil)],
            riderCondition: nil,
            elevation: nil,
            splits: [],
            rideLink: nil
        )
        var choices = ShareCardChoices()
        choices.size = size
        choices.showRoute = route
        choices.showBadge = badge
        choices.fields = [.distance]
        return ShareCardContent(facts: facts, choices: choices)
    }

    func testFrameIsTheMapAreaWithThePaddedRouteBoxInside() throws {
        let c = content()
        let layout = PostcardLayout(c)
        let frame = try XCTUnwrap(ShareCardBackdrop.frame(for: c))
        let unit = c.size.canvas.pixelSize.width / ShareCardRenderer.designWidth
        XCTAssertEqual(frame.size.width, (layout.mapArea.width * unit).rounded())
        XCTAssertEqual(frame.size.height, (layout.mapArea.height * unit).rounded())
        let box = try XCTUnwrap(layout.routeBox).insetBy(dx: 48, dy: 48)
        XCTAssertEqual(frame.routeBox.minY, (box.minY - layout.mapArea.minY) * unit, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frame.routeBox.maxY, frame.size.height, "the route box stays inside the map area, clear of the footer")
        XCTAssertNotNil(ShareCardBackdrop.frame(for: content(size: .story)))
    }

    func testNoRouteMeansNoBasemap() {
        XCTAssertNil(ShareCardBackdrop.frame(for: content(route: false)))
    }

    func testMapRectCentresTheRouteInItsBoxAndFitsTheTighterAxis() throws {
        let frame = try XCTUnwrap(ShareCardBackdrop.frame(for: content()))
        let points = loop.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)) }
        let rect = try XCTUnwrap(ShareCardBackdrop.mapRect(for: points, frame: frame))
        // Frame points per map point, and where each route point lands in the frame.
        let scale = Double(frame.size.width) / rect.width
        XCTAssertEqual(Double(frame.size.height) / rect.height, scale, accuracy: scale * 1e-9, "no stretch")
        let xs = points.map { ($0.x - rect.minX) * scale }, ys = points.map { ($0.y - rect.minY) * scale }
        let box = frame.routeBox
        XCTAssertEqual((xs.min()! + xs.max()!) / 2, Double(box.midX), accuracy: 0.5)
        XCTAssertEqual((ys.min()! + ys.max()!) / 2, Double(box.midY), accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(xs.min()!, Double(box.minX) - 0.5)
        XCTAssertLessThanOrEqual(xs.max()!, Double(box.maxX) + 0.5)
        XCTAssertGreaterThanOrEqual(ys.min()!, Double(box.minY) - 0.5)
        XCTAssertLessThanOrEqual(ys.max()!, Double(box.maxY) + 0.5)
        let fillsWidth = abs((xs.max()! - xs.min()!) - Double(box.width)) < 0.5
        let fillsHeight = abs((ys.max()! - ys.min()!) - Double(box.height)) < 0.5
        XCTAssertTrue(fillsWidth || fillsHeight, "fitted on the tighter axis")
    }

    func testFewerThanTwoPointsHaveNoMapRect() throws {
        let frame = try XCTUnwrap(ShareCardBackdrop.frame(for: content()))
        XCTAssertNil(ShareCardBackdrop.mapRect(for: [MKMapPoint(x: 1, y: 1)], frame: frame))
    }
}
