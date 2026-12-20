import UIKit
import XCTest
@testable import track_me_ios

final class RoutePrivacyTrimTests: XCTestCase {
    private func point(_ index: Int) -> GPSPoint {
        GPSPoint(
            latitude: 0,
            longitude: Double(index) * 0.001,
            altitude: 0,
            accuracy: 1,
            speed: 1,
            timestamp: Date(timeIntervalSince1970: Double(index))
        )
    }

    func testShortRouteIsHiddenWhenTrimOnAndPreservedWhenTrimOff() {
        let points = [point(0), point(1)]
        let hidden = RoutePrivacyTrim.trimWithOutcome(points, trimMeters: 200_000)
        XCTAssertTrue(hidden.points.isEmpty)
        XCTAssertTrue(hidden.hiddenTooShortToTrim)
        XCTAssertTrue(RoutePrivacyTrim.trim(points, trimMeters: 200_000).isEmpty)

        let untrimmed = RoutePrivacyTrim.trimWithOutcome(points, trimMeters: 0)
        XCTAssertEqual(untrimmed.points.map(\.id), points.map(\.id))
        XCTAssertFalse(untrimmed.hiddenTooShortToTrim)
    }

    func testLongRouteTrimsBothEndsAndPreservesOrder() {
        let points = (0..<6).map(point)
        let trimmed = RoutePrivacyTrim.trim(points, trimMeters: 100)
        XCTAssertGreaterThan(trimmed.count, 1)
        XCTAssertGreaterThan(trimmed.first!.longitude, points.first!.longitude)
        XCTAssertLessThan(trimmed.last!.longitude, points.last!.longitude)
        XCTAssertEqual(trimmed.map(\.id), Array(points[1...4]).map(\.id))
    }

    func testExact400mBoundaryIsHiddenAndJustOverIsTrimmed() {
        let start = point(0)
        let end = point(1)
        let segment = RoutePrivacyTrim.distanceMeters(start, end)
        let exactlyDoubleTrim = RoutePrivacyTrim.trimWithOutcome([start, end], trimMeters: segment / 2.0)
        XCTAssertTrue(exactlyDoubleTrim.points.isEmpty)
        XCTAssertTrue(exactlyDoubleTrim.hiddenTooShortToTrim)

        let mid1 = GPSPoint(latitude: 0, longitude: 0.00185, altitude: 0, accuracy: 1, speed: 1, timestamp: Date(timeIntervalSince1970: 1))
        let mid2 = GPSPoint(latitude: 0, longitude: 0.00195, altitude: 0, accuracy: 1, speed: 1, timestamp: Date(timeIntervalSince1970: 2))
        let endLong = GPSPoint(latitude: 0, longitude: 0.00380, altitude: 0, accuracy: 1, speed: 1, timestamp: Date(timeIntervalSince1970: 3))
        let longRoute = [start, mid1, mid2, endLong]
        let total = zip(longRoute, longRoute.dropFirst()).reduce(0.0) { $0 + RoutePrivacyTrim.distanceMeters($1.0, $1.1) }
        XCTAssertGreaterThan(total, 400.0)
        let trimmed = RoutePrivacyTrim.trimWithOutcome(longRoute, trimMeters: 200.0)
        XCTAssertFalse(trimmed.hiddenTooShortToTrim)
        XCTAssertEqual(trimmed.points.map(\.id), [mid1.id, mid2.id])
    }

    func testExportPreviewClearsSnapshotAndDisablesVideoWhenHidden() {
        let shortRoute = [point(0), point(1)]
        XCTAssertNil(ExportPreviewView.snapshotPoints(shortRoute, privacyTrim: true))
        XCTAssertTrue(ExportPreviewView.shouldClearSnapshot(shortRoute, privacyTrim: true))
        XCTAssertFalse(ExportPreviewView.canExportVideo(shortRoute, privacyTrim: true))

        XCTAssertEqual(ExportPreviewView.snapshotPoints(shortRoute, privacyTrim: false)?.map(\.id), shortRoute.map(\.id))
        XCTAssertFalse(ExportPreviewView.shouldClearSnapshot(shortRoute, privacyTrim: false))
        XCTAssertTrue(ExportPreviewView.canExportVideo(shortRoute, privacyTrim: false))
    }

    func testCustomExportNeverSeedsUntrimmedSnapshotOrSharesWhileRendering() {
        let placeholder = UIImage()
        XCTAssertNil(ExportPreviewView.initialSnapshot(placeholder, demoMode: false))
        XCTAssertNotNil(ExportPreviewView.initialSnapshot(placeholder, demoMode: true))
        XCTAssertFalse(ExportPreviewView.canShareCustomImage(hasImage: true, isRendering: true))
        XCTAssertFalse(ExportPreviewView.canShareCustomImage(hasImage: false, isRendering: false))
        XCTAssertTrue(ExportPreviewView.canShareCustomImage(hasImage: true, isRendering: false))
    }
}
