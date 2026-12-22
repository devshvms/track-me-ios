import CoreGraphics
import XCTest
@testable import track_me_ios

final class InspectionViewportTests: XCTestCase {
    func testAdjacentGridCellsStillRespectTheMinimum() {
        let points = [
            CGPoint(x: 47, y: 47), CGPoint(x: 48, y: 47), CGPoint(x: 80, y: 80),
            CGPoint(x: 95, y: 47), CGPoint(x: 143, y: 47)
        ]
        XCTAssertEqual(
            InspectionViewport.spaced(points, in: CGSize(width: 300, height: 300)) { $0 },
            [points[0], points[3], points[4]]
        )
    }

    func testOverviewThinsMarkersAndZoomRestoresThem() {
        let markers = Array(0...20)
        let viewport = CGSize(width: 1_000, height: 400)
        XCTAssertEqual(InspectionViewport.spaced(markers, in: viewport) {
            CGPoint(x: $0 * 8, y: 50)
        }, [0, 6, 12, 18])
        XCTAssertEqual(InspectionViewport.spaced(markers, in: viewport) {
            CGPoint(x: $0 * 48, y: 50)
        }, markers)
    }
}
