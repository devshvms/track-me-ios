import CoreGraphics
import CoreLocation
import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): a gap in a recording shows as a thin dashed straight line, never as a solid
/// stretch of route (SCOPE_1.9.8 §13).
@MainActor
final class RecapGapDrawingTests: XCTestCase {
    private struct Segment: Equatable {
        let from: CGPoint
        let to: CGPoint
    }

    func testFlattenedRunsMarkEachGapSegment() {
        let a = CLLocationCoordinate2D(latitude: 1, longitude: 1)
        let b = CLLocationCoordinate2D(latitude: 1, longitude: 2)
        let c = CLLocationCoordinate2D(latitude: 1, longitude: 5)
        let d = CLLocationCoordinate2D(latitude: 1, longitude: 6)
        let e = CLLocationCoordinate2D(latitude: 1, longitude: 9)
        let route = RecapRoute(runs: [[a, b], [c, d], [e]], placeStart: a, placeEnd: e)

        let flat = route.flattened
        XCTAssertEqual(flat.points.map(\.longitude), [1, 2, 5, 6, 9])
        XCTAssertEqual(flat.gapSegments, [1, 3])   // b→c and d→e cross gaps
        XCTAssertEqual(RecapRoute(runs: [[a, b, c]], placeStart: a, placeEnd: c).flattened.gapSegments, [])
    }

    func testFullyDrawnRouteStrokesRunsSolidAndTheGapDashed() {
        // Two runs, (0,0)→(100,0) and (300,0)→(400,0), with a recording gap between them.
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 300, y: 0), CGPoint(x: 400, y: 0)]
        let cum = RecapFrameComposer.cumulativeLengths(pts)
        let paths = RecapFrameComposer.routePaths(pts, gapSegments: [1], cumulative: cum, upTo: cum.last!, transform: .identity)

        XCTAssertEqual(segments(paths.solid), [Segment(from: pts[0], to: pts[1]), Segment(from: pts[2], to: pts[3])])
        XCTAssertEqual(segments(paths.dashed), [Segment(from: pts[1], to: pts[2])])
        XCTAssertEqual(paths.head, pts[3])
    }

    func testHeadInsideTheGapDrawsOnlyPartOfTheDashedLine() {
        let pts = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 300, y: 0), CGPoint(x: 400, y: 0)]
        let cum = RecapFrameComposer.cumulativeLengths(pts)
        // 200 of 400: halfway across the gap.
        let paths = RecapFrameComposer.routePaths(pts, gapSegments: [1], cumulative: cum, upTo: 200,
                                                  transform: CGAffineTransform(scaleX: 2, y: 2))

        XCTAssertEqual(segments(paths.solid), [Segment(from: .zero, to: CGPoint(x: 200, y: 0))])
        XCTAssertEqual(segments(paths.dashed), [Segment(from: CGPoint(x: 200, y: 0), to: CGPoint(x: 400, y: 0))])
        XCTAssertEqual(paths.head, CGPoint(x: 400, y: 0))
    }

    /// The straight segments a path strokes; a `move` starts a new one.
    private func segments(_ path: CGPath) -> [Segment] {
        var out: [Segment] = []
        var current = CGPoint.zero
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                current = e.points[0]
            case .addLineToPoint:
                out.append(Segment(from: current, to: e.points[0]))
                current = e.points[0]
            default:
                XCTFail("unexpected path element \(e.type.rawValue)")
            }
        }
        return out
    }
}
