import CoreLocation
import UIKit
import XCTest
@testable import track_me_ios

@MainActor
final class RecapKeyframeBuilderTests: XCTestCase {
    private func plan(trips: [Int], overviewsAfter: [Int]) -> RecapTimeline.Plan {
        RecapTimeline.Plan(trips: trips.map { RecapTimeline.TripShot(tripIndex: $0, flyStart: 0, drawStart: 0, drawEnd: 0, holdEnd: 0) },
                           overviews: overviewsAfter.map { RecapTimeline.OverviewShot(afterTripIndex: $0, start: 0, end: 0) },
                           countedOnly: [], speedScale: 1, outroStart: 40, durationSeconds: 45)
    }

    /// Trip `i` runs 1 km east from its own start, 1 km apart.
    private func routes(_ count: Int) -> [[CLLocationCoordinate2D]] {
        (0..<count).map { i in
            (0...3).map { CLLocationCoordinate2D(latitude: 12.9 + Double(i) * 0.01, longitude: 77.5 + Double($0) * 0.003) }
        }
    }

    func testEachShotFramesTheSameTripsAsAndroid() {
        let sets = RecapKeyframeBuilder.subsets(plan: plan(trips: [0, 2, 3], overviewsAfter: [2, 4]), count: 5)
        XCTAssertEqual(sets.wide, [0, 1, 2, 3, 4])
        XCTAssertEqual(sets.perTrip, [0: [0], 2: [2], 3: [3]])
        XCTAssertEqual(sets.overviews, [2: [0, 1, 2, 3], 4: [0, 1, 2, 3, 4]], "after trip i: 0 to i + 1, kept inside the list")
    }

    func testEveryShotCarriesOnlyItsOwnRoutesAndTheEndCardReusesTheWideShot() async {
        var calls: [[Int]] = []
        let image = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 128)).image { _ in }
        let frames = await RecapKeyframeBuilder.build(routes: routes(4), plan: plan(trips: [0, 1, 3], overviewsAfter: [1]),
                                                      snapshot: { framing, subset, _ in
            calls.append(subset.keys.sorted())
            XCTAssertEqual(framing.count, subset.values.reduce(0) { $0 + $1.count }, "frames exactly its own routes")
            return (image, subset.mapValues { $0.map { _ in CGPoint(x: 1, y: 2) } })
        })
        XCTAssertEqual(calls, [[0, 1, 2, 3], [0], [1], [3], [0, 1, 2]], "wide, each trip, then the overview; no second wide shot")
        XCTAssertEqual(frames.perTrip[3]?.routes.keys.sorted(), [3])
        XCTAssertEqual(frames.overviews[1]?.routes.keys.sorted(), [0, 1, 2])
        XCTAssertTrue(frames.final === frames.wide)
        XCTAssertNotNil(frames.perTrip[0]?.image(), "the JPEG decodes")
    }

    func testAFailedSnapshotFallsBackToTheFittedRoutesOnTheDarkFill() async throws {
        let pixels = RecapKeyframeBuilder.pixels
        let frames = await RecapKeyframeBuilder.build(routes: routes(2), plan: plan(trips: [0, 1], overviewsAfter: []),
                                                      snapshot: { _, _, _ in throw URLError(.notConnectedToInternet) })
        let box = RecapKeyframeBuilder.fallbackBox(pixels).insetBy(dx: -0.5, dy: -0.5)
        let own = try XCTUnwrap(frames.perTrip[1]?.routes[1])
        XCTAssertEqual(own.count, 4)
        XCTAssertTrue(own.allSatisfy { box.contains($0) }, "inside Android's box")
        XCTAssertEqual(own.first?.x ?? 0, box.minX + 0.5, accuracy: 1, "a lone east-west trip spans the box's width")
        let wide = try XCTUnwrap(frames.wide.routes[0])
        XCTAssertTrue(wide.allSatisfy { box.contains($0) })
        XCTAssertEqual(frames.wide.width, pixels.width)
        XCTAssertNotNil(frames.wide.image())
    }

    func testATripWithNoPointsNeverReachesTheMap() async {
        var routes = routes(2)
        routes[1] = []
        var framed: [[Int]] = []
        let image = UIGraphicsImageRenderer(size: CGSize(width: 72, height: 128)).image { _ in }
        let frames = await RecapKeyframeBuilder.build(routes: routes, plan: plan(trips: [0, 1], overviewsAfter: []),
                                                      snapshot: { _, subset, _ in
            framed.append(subset.keys.sorted())
            return (image, subset.mapValues { $0.map { _ in .zero } })
        })
        XCTAssertEqual(framed, [[0, 1], [0]], "the empty trip's own shot is the fallback")
        XCTAssertEqual(frames.perTrip[1]?.routes[1], [])
    }
}
