import XCTest
@testable import track_me_ios

@MainActor
final class RideChartReadModelTests: XCTestCase {

    func testRideWithEveryAltitudeAtZeroHasNoAltitudeData() {
        func samples(_ altitude: (Int) -> Double) -> [RideChartSample] {
            (0..<6).map { i in
                RideChartSample(
                    rawIndex: i,
                    timestampMillis: 1_700_000_000_000 + Int64(i) * 1_000,
                    speedMps: 3.0,
                    altitudeMeters: altitude(i),
                    cumulativeDistanceMeters: Double(i) * 3.0,
                    pauseKind: .none
                )
            }
        }
        XCTAssertFalse(RideChartReadModel.build(samples: samples { _ in 0 }).hasAltitudeData)
        XCTAssertTrue(RideChartReadModel.build(samples: samples { $0 == 3 ? 0.4 : 0 }).hasAltitudeData)
        XCTAssertTrue(RideChartReadModel.build(samples: samples { _ in -12 }).hasAltitudeData, "below sea level is still data")
        XCTAssertFalse(RideChartReadModel.empty.hasAltitudeData)
    }

    func testTwentyFiveMinuteAutoPauseCollapsesIntoOneStripWithMovingVsElapsedSplit() {
        let base: Int64 = 1_700_000_000_000
        var samples: [RideChartSample] = []
        for i in 0..<5 {
            samples.append(RideChartSample(
                rawIndex: i,
                timestampMillis: base + Int64(i) * 1_000,
                speedMps: 3.0,
                altitudeMeters: 100.0,
                cumulativeDistanceMeters: Double(i) * 3.0,
                pauseKind: .none
            ))
        }
        let pauseStart = base + 5_000
        for m in 0..<25 {
            samples.append(RideChartSample(
                rawIndex: 5 + m,
                timestampMillis: pauseStart + Int64(m) * 60_000,
                speedMps: 0.0,
                altitudeMeters: 100.0,
                cumulativeDistanceMeters: 12.0,
                pauseKind: .auto
            ))
        }
        let resumeTs = pauseStart + 25 * 60_000
        for i in 0..<5 {
            samples.append(RideChartSample(
                rawIndex: 30 + i,
                timestampMillis: resumeTs + Int64(i) * 1_000,
                speedMps: 3.0,
                altitudeMeters: 100.0,
                cumulativeDistanceMeters: 12.0 + Double(i + 1) * 3.0,
                pauseKind: .none
            ))
        }

        let model = RideChartReadModel.build(samples: samples)
        XCTAssertTrue(model.isPlottable)
        XCTAssertEqual(model.autoPauseIntervals.count, 1)
        let strip = model.autoPauseIntervals[0]
        XCTAssertEqual(strip.kind, .auto)
        XCTAssertEqual(strip.elapsedDurationMillis, 25 * 60_000)
        XCTAssertEqual(strip.startRawIndex, 5)
        XCTAssertEqual(strip.endRawIndex, 29)
        XCTAssertEqual(model.pauseInterval(containing: 15), strip)

        XCTAssertEqual(model.visiblePauseIntervals(showAutoPauses: true).count, 1)
        XCTAssertTrue(model.visiblePauseIntervals(showAutoPauses: false).isEmpty)

        XCTAssertEqual(model.totalElapsedMillis, resumeTs + 4_000 - base)
        XCTAssertEqual(model.totalMovingMillis, 8_000)
        XCTAssertEqual(model.elapsedMillis(forRawIndex: 34), resumeTs + 4_000 - base)
        XCTAssertEqual(model.movingMillis(forRawIndex: 34), 8_000)
    }

    func testStrictThreeWayPauseKeepsManualAndUnknownVisibleWhenAutoHidden() {
        let base: Int64 = 1_700_000_000_000
        let samples = [
            RideChartSample(rawIndex: 0, timestampMillis: base, speedMps: 3, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .none),
            RideChartSample(rawIndex: 1, timestampMillis: base + 1_000, speedMps: 0, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .auto),
            RideChartSample(rawIndex: 2, timestampMillis: base + 2_000, speedMps: 3, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .none),
            RideChartSample(rawIndex: 3, timestampMillis: base + 3_000, speedMps: 0, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .manual),
            RideChartSample(rawIndex: 4, timestampMillis: base + 4_000, speedMps: 3, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .none),
            RideChartSample(rawIndex: 5, timestampMillis: base + 5_000, speedMps: 0, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .unknown),
            RideChartSample(rawIndex: 6, timestampMillis: base + 6_000, speedMps: 3, altitudeMeters: 100, cumulativeDistanceMeters: nil, pauseKind: .none)
        ]

        let model = RideChartReadModel.build(samples: samples)
        XCTAssertEqual(model.pauseIntervals.count, 3)
        XCTAssertEqual(model.autoPauseIntervals.count, 1)
        XCTAssertEqual(model.nonAutoPauseIntervals.count, 2)
        XCTAssertEqual(model.visiblePauseIntervals(showAutoPauses: false).map(\.kind), [.manual, .unknown])
    }

    func testOneHourAndEightHourOneHzTracesStayBoundedByPlotWidth() {
        let base: Int64 = 1_700_000_000_000
        for hours in [1, 8] {
            let count = hours * 3_600
            let samples = (0..<count).map { i in
                let alt = (1_000...1_200).contains(i) ? 100.0 + Double(i - 1_000) * 0.5 : 100.0
                return RideChartSample(
                    rawIndex: i,
                    timestampMillis: base + Int64(i) * 1_000,
                    speedMps: 3.0,
                    altitudeMeters: alt,
                    cumulativeDistanceMeters: Double(i) * 3.0,
                    pauseKind: .none
                )
            }
            let model = RideChartReadModel.build(samples: samples)
            let buckets = model.buildBuckets(viewport: .full, plotWidthPx: 1_080)
            XCTAssertLessThanOrEqual(buckets.count, RideChartReadModel.maxPlotBuckets + 1)
            XCTAssertGreaterThanOrEqual(buckets.map(\.maxAltitude).max() ?? 0, 199.0)
            XCTAssertEqual(buckets[buckets.count / 2].speedMps, 3.0, accuracy: 0.2)
            let midRaw = model.nearestRawIndex(forVisualX: model.maxVisualX * 0.5)
            XCTAssertLessThanOrEqual(abs(midRaw - count / 2), 2)
        }
    }

    func testViewportZoomPanFocusAndReset() {
        let full = RideChartViewport.full
        XCTAssertFalse(full.isZoomed)

        let zoomed = full.zoomIn(anchorFraction: 0.5)
        XCTAssertTrue(zoomed.isZoomed)
        XCTAssertEqual(zoomed.startFraction, 0.25, accuracy: 0.001)
        XCTAssertEqual(zoomed.endFraction, 0.75, accuracy: 0.001)

        let panned = zoomed.panBy(deltaFraction: 0.5)
        XCTAssertEqual(panned.startFraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(panned.endFraction, 1.0, accuracy: 0.001)

        let focused = full.focusInterval(start: 0.6, end: 0.2)
        XCTAssertEqual(focused.startFraction, 0.2, accuracy: 0.001)
        XCTAssertEqual(focused.endFraction, 0.6, accuracy: 0.001)

        XCTAssertEqual(zoomed.zoomOut(anchorFraction: 0.5), .full)
    }

    func testTelemetryPropertiesAndDurationFormatting() {
        XCTAssertEqual(TelemetryManager.rideDetailExpandedProperties(surface: "map") as? [String: String], ["surface": "map"])
        XCTAssertEqual(TelemetryManager.rideDetailExpandedProperties(surface: "chart") as? [String: String], ["surface": "chart"])
        XCTAssertEqual(TelemetryManager.rideDetailExpandedProperties(surface: "other") as? [String: String], ["surface": "chart"])
        XCTAssertEqual(TelemetryManager.autoPauseToggledProperties(shown: true) as? [String: Bool], ["shown": true])
        XCTAssertEqual(TelemetryManager.autoPauseToggledProperties(shown: false) as? [String: Bool], ["shown": false])

        XCTAssertEqual(formatInspectionDuration(0), "00:00")
        XCTAssertEqual(formatInspectionDuration(25 * 60_000), "25:00")
        XCTAssertEqual(formatInspectionDuration((3_600 + 309) * 1_000), "1:05:09")
    }

    func testContinuousPinchZoomFromStartViewport() {
        let start = RideChartViewport.full
        // Simulate 30 frames of 2x pinch (0.5s @ 60Hz) — always scaling from startViewport
        var current = start
        for frame in 1...30 {
            let scale = 1.0 + (Double(frame) / 30.0)
            current = start.zoomed(toSpan: start.span / scale, anchorFraction: 0.5)
        }
        XCTAssertEqual(current.span, 0.5, accuracy: 0.001)
    }

    func testElapsedMillisUsesRideStartMillisRegardlessOfTrim() {
        let rideStart: Int64 = 1_700_000_000_000
        let trimmed = (0..<10).map { i in
            RideChartSample(
                rawIndex: i,
                timestampMillis: rideStart + 120_000 + Int64(i) * 1_000,
                speedMps: 3.0,
                altitudeMeters: 100.0 + Double(i),
                cumulativeDistanceMeters: Double(i) * 3.0,
                pauseKind: .none
            )
        }
        let model = RideChartReadModel.build(samples: trimmed, rideStartMillis: rideStart)
        XCTAssertEqual(model.elapsedMillis(forRawIndex: 0), 120_000)
        XCTAssertEqual(model.elapsedMillis(forRawIndex: 5), 125_000)
        XCTAssertLessThan(model.minSpeedKmh, 3.0 * 3.6)
        XCTAssertGreaterThan(model.maxSpeedKmh, 3.0 * 3.6)
        XCTAssertLessThan(model.minAltitude, 100.0)
        XCTAssertGreaterThan(model.maxAltitude, 109.0)
    }
}
