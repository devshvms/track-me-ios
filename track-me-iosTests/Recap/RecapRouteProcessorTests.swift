import CoreLocation
import XCTest
@testable import track_me_ios

/// TASK-465: the recap route line is the rider's own track, trimmed and cleaned (SCOPE_1.9.8 §13).
/// Synthetic tracks on the equator, where 1° of longitude is about 111.32 km.
@MainActor
final class RecapRouteProcessorTests: XCTestCase {
    private let metersPerDegree = 111_320.0

    private func point(east: Double, north: Double = 0, at seconds: Double, paused: Bool = false) -> GPSPoint {
        GPSPoint(latitude: north / metersPerDegree, longitude: east / metersPerDegree, altitude: 0, accuracy: 5,
                 speed: 10, timestamp: Date(timeIntervalSince1970: 1_000_000 + seconds), isPaused: paused)
    }

    /// A straight drive east: one fix every `step` metres, every 5 s.
    private func straightDrive(meters: Double, step: Double = 50) -> [GPSPoint] {
        stride(from: 0.0, through: meters, by: step).enumerated().map { i, east in point(east: east, at: Double(i) * 5) }
    }

    private func meters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    func testTheFirstAndLast300mAreTrimmed() throws {
        let raw = straightDrive(meters: 2_000)
        let route = RecapRouteProcessor.process(raw, persona: .carDrive)
        let run = try XCTUnwrap(route.runs.first)
        XCTAssertEqual(route.runs.count, 1)
        XCTAssertEqual(run.count, 2, "a straight line simplifies to its two ends")
        XCTAssertGreaterThanOrEqual(meters(run[0], raw[0].coordinate), 299)
        XCTAssertLessThan(meters(run[0], raw[0].coordinate), 360)
        XCTAssertGreaterThanOrEqual(meters(try XCTUnwrap(run.last), try XCTUnwrap(raw.last).coordinate), 299)
        XCTAssertEqual(route.placeEnd?.longitude, run.last?.longitude)
    }

    func testATripTooShortToTrimDrawsNothingButKeepsItsEndsForPlaceNames() throws {
        let raw = straightDrive(meters: 550)
        let route = RecapRouteProcessor.process(raw, persona: .walk)
        XCTAssertTrue(route.runs.isEmpty)
        XCTAssertFalse(route.isDrawable)
        XCTAssertEqual(try XCTUnwrap(route.placeEnd).longitude, try XCTUnwrap(raw.last).coordinate.longitude, accuracy: 1e-12)
    }

    func testAGPSSpikeNeverReachesTheLine() {
        var raw = straightDrive(meters: 3_000)
        // A fix 2 km north of the road, 5 s after the one before it.
        raw[30] = point(east: 1_500, north: 2_000, at: 150)
        let route = RecapRouteProcessor.process(raw, persona: .carDrive)
        let farthestNorth = route.runs.joined().map { $0.latitude * metersPerDegree }.max() ?? .infinity
        XCTAssertLessThan(farthestNorth, 1, "the spike was dropped, so the line stays on the road")
    }

    func testStandingStillJitterIsDropped() {
        let start = Date(timeIntervalSince1970: 0)
        func sample(_ east: Double, _ t: Double) -> RecapTrackSample {
            let c = CLLocationCoordinate2D(latitude: 0, longitude: east / metersPerDegree)
            return RecapTrackSample(raw: c, drawn: c, time: start.addingTimeInterval(t))
        }
        let run = [sample(0, 0), sample(1, 5), sample(2.5, 10), sample(3.5, 15), sample(40, 25), sample(41, 30), sample(90, 40)]
        let kept = RecapRouteProcessor.dropSpikesAndJitter(run, speedCeiling: 30)
        XCTAssertEqual(kept.map { ($0.longitude * metersPerDegree).rounded() }, [0, 40, 90])
    }

    func testAGapInTheRecordingSplitsTheRouteIntoRuns() throws {
        // 1.5 km, then 40 s and 3 km with no fixes (75 m/s, faster than a car plausibly goes), then 1.5 km.
        let before = straightDrive(meters: 1_500)
        let after = stride(from: 4_500.0, through: 6_000, by: 50).enumerated().map { i, east in
            point(east: east, at: 150 + 40 + Double(i) * 5)
        }
        let route = RecapRouteProcessor.process(before + after, persona: .carDrive)
        XCTAssertEqual(route.runs.count, 2)
        XCTAssertEqual(route.gapCount, 1)
        let gapStart = try XCTUnwrap(route.runs[0].last), gapEnd = try XCTUnwrap(route.runs[1].first)
        XCTAssertEqual(meters(gapStart, gapEnd), 3_000, accuracy: 60, "the dashed line spans only the unrecorded part")
    }

    func testAPauseAlsoSplitsTheRoute() {
        var raw = straightDrive(meters: 3_000)
        raw[30] = point(east: 1_500, at: 150, paused: true)
        XCTAssertEqual(RecapRouteProcessor.process(raw, persona: .carDrive).runs.count, 2)
    }

    func testACurveIsSimplifiedSmoothedAndStaysCloseToTheTrack() throws {
        // A half circle of radius 1 km: 400 fixes, about 8 m apart.
        let raw = (0..<400).map { i -> GPSPoint in
            let a = Double.pi * Double(i) / 399
            return point(east: 1_000 - 1_000 * cos(a), north: 1_000 * sin(a), at: Double(i) * 2)
        }
        let route = RecapRouteProcessor.process(raw, persona: .cycling)
        let line = try XCTUnwrap(route.runs.first)
        XCTAssertEqual(route.runs.count, 1)
        XCTAssertLessThan(line.count, 120, "simplified")
        XCTAssertGreaterThan(line.count, 10)
        let trimmed = RoutePrivacyTrim.trim(raw, trimMeters: RecapRouteProcessor.privacyTrimMeters).map(\.coordinate)
        let epsilon = RecapRouteProcessor.simplifyTolerance(trimmed)
        for p in trimmed {
            let nearest = zip(line, line.dropFirst()).map { RecapRouteProcessor.distanceToSegment(p, $0, $1) }.min() ?? .infinity
            XCTAssertLessThanOrEqual(nearest, epsilon * 2, "every recorded fix stays close to the drawn line")
        }
    }

    func testDouglasPeuckerAndChaikinKeepTheEnds() {
        let pts = (0..<50).map { CLLocationCoordinate2D(latitude: sin(Double($0) / 5) * 0.01, longitude: Double($0) * 0.001) }
        let simplified = RecapRouteProcessor.douglasPeucker(pts, epsilon: 0.0005)
        XCTAssertLessThan(simplified.count, pts.count)
        let smooth = RecapRouteProcessor.chaikinOnce(simplified)
        XCTAssertEqual(smooth.count, 2 * (simplified.count - 1) + 2)
        XCTAssertEqual(smooth.first?.longitude, pts.first?.longitude)
        XCTAssertEqual(smooth.last?.longitude, pts.last?.longitude)
        XCTAssertEqual(RecapRouteProcessor.chaikinOnce(Array(pts.prefix(2))).count, 2)
    }
}
