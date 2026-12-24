import XCTest
@testable import track_me_ios

/// TASK-469 (iOS): the ride screen's figures (SCOPE_1.9.8 §15). Cases follow Android's
/// `ActiveRideHudPanelTest` (#89) where the two agree.
@MainActor
final class RideHudMetricsTests: XCTestCase {
    func testWalkAndRunShowPaceAndEverythingElseShowsSpeed() {
        XCTAssertTrue(RideHudMetrics.usesPace(.walk))
        XCTAssertTrue(RideHudMetrics.usesPace(.run), "§15: Run shows pace too (today's iOS screen shows speed)")
        for persona in [RidePersona.cycling, .bikeDrive, .carDrive, .auto] {
            XCTAssertFalse(RideHudMetrics.usesPace(persona), "\(persona)")
        }
    }

    func testAWalkShowsPaceAndItsAverageNeverSpeed() {
        // 2.5 km in 25:00 with 6.0 km/h now: 10:00 /km now, 10:00 /km average.
        let line = RideHudMetrics.line(persona: .walk, currentSpeedMps: 6.0 / 3.6, distanceMeters: 2_500,
                                       durationSeconds: 25 * 60, unit: .metric)
        XCTAssertEqual(line.kind, .pace)
        XCTAssertEqual(line.current, "10:00")
        XCTAssertEqual(line.average, "10:00")
        XCTAssertEqual(line.unit, "/km")
        XCTAssertEqual(line.averageAccessibility, "10:00 /km")
        XCTAssertFalse([line.current, line.average, line.unit].contains { $0.contains("km/h") }, "never both")
    }

    func testARideShowsSpeedAndItsAverage() {
        // As Android's test: 24.5 km/h now, 21.3 km/h average.
        let line = RideHudMetrics.line(persona: .cycling, currentSpeedMps: 24.5 / 3.6, distanceMeters: 21_300,
                                       durationSeconds: 3_600, unit: .metric)
        XCTAssertEqual(line.kind, .speed)
        XCTAssertEqual(line.current, String(format: "%.1f", locale: Locale.current, 24.5))
        XCTAssertEqual(line.average, String(format: "%.1f", locale: Locale.current, 21.3))
        XCTAssertEqual(line.unit, "km/h")
        XCTAssertFalse(line.unit.hasPrefix("/"), "never pace")
    }

    func testPaceFollowsTheRidersUnit() {
        let line = RideHudMetrics.line(persona: .run, currentSpeedMps: 1609.344 / 480, distanceMeters: 1609.344,
                                       durationSeconds: 480, unit: .imperial)
        XCTAssertEqual(line.current, "8:00")
        XCTAssertEqual(line.average, "8:00")
        XCTAssertEqual(line.unit, "/mi")
        XCTAssertEqual(RideHudMetrics.line(persona: .carDrive, currentSpeedMps: 0, distanceMeters: 0,
                                           durationSeconds: 0, unit: .imperial).unit, "mph")
    }

    func testBeforeTheRideHasDistanceTheAverageIsEmptyNotMadeUp() {
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 0, durationSeconds: 0), 0)
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 500, durationSeconds: 0), 0)
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: .nan, durationSeconds: 60), 0)
        // As Android: 5,000 m in 1,000 s = 5 m/s.
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 5_000, durationSeconds: 1_000), 5)
        let walk = RideHudMetrics.line(persona: .walk, currentSpeedMps: 0, distanceMeters: 0, durationSeconds: 0, unit: .metric)
        XCTAssertEqual(walk.current, "--")
        XCTAssertEqual(walk.average, "--")
        let ride = RideHudMetrics.line(persona: .cycling, currentSpeedMps: -1, distanceMeters: 0, durationSeconds: 10, unit: .metric)
        XCTAssertEqual(ride.current, String(format: "%.1f", locale: Locale.current, 0.0), "a negative speed from Core Location reads 0")
    }

    func testGpsPillShowsTheAccuracyWhenKnown() {
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(nil, unit: .metric), "GPS")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(-1, unit: .metric), "GPS", "Core Location's 'invalid'")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(5.7, unit: .metric), "GPS ±6 m")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(5.7, unit: .imperial), "GPS ±19 ft")
    }
}
