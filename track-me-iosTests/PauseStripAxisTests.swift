import XCTest
@testable import track_me_ios

/// Ride Details chart: every pause is one thin strip of a fixed width (qa/1.9.8/pause-strip/SPEC.md,
/// shvm 29 Dec). A 24-minute auto-pause sampled every 2 s used to take 29% of a 56-minute chart.
/// Android: `PauseStripAxisTest`.
@MainActor
final class PauseStripAxisTests: XCTestCase {

    private static let base: Int64 = 1_700_000_000_000

    /// Builds samples from segments: moving at 2 s fixes, or a pause of `kind` every `everyMs`.
    private final class Ride {
        var samples: [RideChartSample] = []
        var t: Int64 = PauseStripAxisTests.base

        @discardableResult
        func move(_ durationMs: Int64, every everyMs: Int64 = 2_000, speed: Double = 5) -> Ride {
            for _ in 0..<Int(durationMs / everyMs) { add(speed, .none); t += everyMs }
            return self
        }

        @discardableResult
        func pause(_ durationMs: Int64, every everyMs: Int64, kind: RidePauseKind = .auto) -> Ride {
            for _ in 0..<max(1, Int(durationMs / everyMs)) { add(0, kind); t += everyMs }
            return self
        }

        @discardableResult
        func gap(_ durationMs: Int64) -> Ride { t += durationMs; return self }

        private func add(_ speed: Double, _ kind: RidePauseKind) {
            samples.append(RideChartSample(
                rawIndex: samples.count,
                timestampMillis: t,
                speedMps: speed,
                altitudeMeters: 900 + Double(samples.count % 7),
                cumulativeDistanceMeters: nil,
                pauseKind: kind
            ))
        }

        func model(hideAutoPauses: Bool = false) -> RideChartReadModel {
            RideChartReadModel.build(samples: samples, rideStartMillis: PauseStripAxisTests.base, hideAutoPauses: hideAutoPauses)
        }
    }

    private func width(_ p: RideChartPauseInterval) -> Double { p.endVisualX - p.startVisualX }

    private func assertMonotonic(_ model: RideChartReadModel, file: StaticString = #filePath, line: UInt = #line) {
        for i in 1..<model.visualX.count where model.visualX[i] < model.visualX[i - 1] {
            XCTFail("visual X goes back at \(i)", file: file, line: line)
            return
        }
    }

    private let minute: Int64 = 60_000

    func testA24MinutePauseHasTheSameWidthAtOneFixEvery2sAndEveryMinute() {
        let dense = Ride().move(30 * minute).pause(24 * minute, every: 2_000).move(26 * minute).model()
        let sparse = Ride().move(30 * minute).pause(24 * minute, every: minute).move(26 * minute).model()
        let denseStrip = try! XCTUnwrap(dense.pauseIntervals.first)
        let sparseStrip = try! XCTUnwrap(sparse.pauseIntervals.first)
        XCTAssertEqual(dense.pauseIntervals.count, 1)
        XCTAssertEqual(width(denseStrip), width(sparseStrip), accuracy: 0.5)
        XCTAssertEqual(width(denseStrip), 0.012 * Double(dense.totalMovingMillis), accuracy: 0.5)
        let share = width(denseStrip) / dense.maxVisualX
        XCTAssertTrue((0.010...0.012).contains(share), "a 24-minute pause is a thin strip now, was 29% (got \(share * 100)%)")
        XCTAssertEqual(denseStrip.elapsedDurationMillis, 24 * minute)
        XCTAssertEqual(dense.totalMovingMillis, sparse.totalMovingMillis)
    }

    func testShortAndLongPausesGetTheSameWidthAndGPSGapsMatchThem() {
        let model = Ride()
            .move(20 * minute).pause(20_000, every: 2_000)
            .move(20 * minute).pause(45 * minute, every: 2_000, kind: .manual)
            .move(20 * minute).gap(10 * minute)
            .move(20 * minute)
            .model()
        XCTAssertEqual(model.pauseIntervals.count, 2)
        let short = model.pauseIntervals[0], long = model.pauseIntervals[1]
        XCTAssertEqual(width(short), width(long), accuracy: 0.5)
        let gap = try! XCTUnwrap(model.gapIntervals.first)
        XCTAssertEqual(gap.endVisualX - gap.startVisualX, width(short), accuracy: 0.5)
        XCTAssertEqual(model.stripWidth, width(short), accuracy: 0.5)
    }

    func testPausedFixesSpreadEvenlyInsideTheStripAndScrubbingStaysInOrder() {
        let model = Ride().move(10 * minute).pause(24 * minute, every: 2_000).move(10 * minute).model()
        assertMonotonic(model)
        let strip = model.pauseIntervals[0]
        let steps = (strip.startRawIndex...(strip.endRawIndex + 1)).map { model.visualX[$0] - model.visualX[$0 - 1] }
        XCTAssertEqual(steps.first!, steps.last!, accuracy: 0.001)
        XCTAssertTrue(steps.allSatisfy { $0 > 0 })
        XCTAssertEqual(strip.startVisualX, model.visualX[strip.startRawIndex - 1])
        XCTAssertEqual(strip.endVisualX, model.visualX[strip.endRawIndex + 1])

        // Scrubbing left to right across the strip visits every paused fix in order; the map marker follows.
        var last = -1
        var visited = Set<Int>()
        let n = 4_000
        for k in 0...n {
            let raw = model.nearestRawIndex(forVisualX: strip.startVisualX + width(strip) * Double(k) / Double(n))
            XCTAssertGreaterThanOrEqual(raw, last)
            last = raw
            visited.insert(raw)
        }
        XCTAssertTrue((strip.startRawIndex...strip.endRawIndex).allSatisfy { visited.contains($0) })
        // Timestamps map onto the same axis, in order (the Live Share band uses this).
        let xs = (0...100).map { model.visualX(forTimestamp: strip.startTimestampMillis + strip.elapsedDurationMillis * Int64($0) / 100) }
        XCTAssertTrue(zip(xs, xs.dropFirst()).allSatisfy { $1 >= $0 })
        XCTAssertTrue(xs.first! >= strip.startVisualX && xs.last! <= strip.endVisualX)
    }

    func testLeadingTrailingAndBackToBackPausesEachTakeOneStripWidth() {
        let model = Ride()
            .pause(5 * minute, every: 2_000)
            .move(30 * minute)
            .pause(3 * minute, every: 2_000).pause(4 * minute, every: 2_000, kind: .manual)
            .move(30 * minute)
            .pause(6 * minute, every: 2_000)
            .model()
        assertMonotonic(model)
        XCTAssertEqual(model.pauseIntervals.count, 4)
        for p in model.pauseIntervals { XCTAssertEqual(width(p), model.stripWidth, accuracy: 0.5) }
        XCTAssertEqual(model.pauseIntervals.first!.startVisualX, 0)
        XCTAssertEqual(model.pauseIntervals.last!.endVisualX, model.maxVisualX, accuracy: 0.5)
        XCTAssertEqual(model.pauseIntervals[1].endVisualX, model.pauseIntervals[2].startVisualX, accuracy: 0.001, "back-to-back strips touch")
    }

    func testFortyShortPausesShrinkEquallyTo15PercentOfTheChart() {
        let ride = Ride()
        for _ in 0..<40 { ride.move(90_000).pause(30_000, every: 2_000) }
        ride.move(90_000)
        let model = ride.model()
        XCTAssertEqual(model.pauseIntervals.count, 40)
        let widths = model.pauseIntervals.map(width)
        XCTAssertEqual(widths.min()!, widths.max()!, accuracy: 0.5)
        XCTAssertEqual(widths.reduce(0, +) / model.maxVisualX, 0.15, accuracy: 0.002)
        XCTAssertLessThan(widths[0], 0.012 * Double(model.totalMovingMillis))
    }

    func testNoPausesOrGapsLeavesTheAxisOnMovingTime() {
        let ride = Ride().move(40 * minute, every: 1_000)
        let model = ride.model()
        XCTAssertTrue(model.pauseIntervals.isEmpty && model.gapIntervals.isEmpty)
        XCTAssertEqual(model.stripWidth, 0)
        for i in model.visualX.indices {
            XCTAssertEqual(model.visualX[i], Double(ride.samples[i].timestampMillis - Self.base))
        }
        XCTAssertEqual(model.maxVisualX, Double(model.totalMovingMillis))
    }

    func testARideWithNoMovingTimeStaysPlottable() {
        let model = Ride().pause(10 * minute, every: 2_000).model()
        XCTAssertTrue(model.isPlottable)
        XCTAssertEqual(model.totalMovingMillis, 0)
        assertMonotonic(model)
        XCTAssertEqual(width(model.pauseIntervals[0]), model.maxVisualX, accuracy: 0.5)
    }

    func testShowAutoPausesOffGivesAutoStripsNoWidthAndTheLinesCloseUp() {
        let ride = Ride()
            .move(20 * minute).pause(24 * minute, every: 2_000)
            .move(20 * minute).pause(5 * minute, every: 2_000, kind: .manual)
            .move(20 * minute)
        let shown = ride.model()
        let hidden = ride.model(hideAutoPauses: true)
        XCTAssertTrue(hidden.autoPausesHidden)
        assertMonotonic(hidden)
        let auto = hidden.autoPauseIntervals[0]
        XCTAssertEqual(width(auto), 0)
        let manual = hidden.nonAutoPauseIntervals[0]
        XCTAssertEqual(width(manual), hidden.stripWidth, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(hidden.stripWidth, shown.stripWidth)
        XCTAssertEqual(hidden.totalMovingMillis, shown.totalMovingMillis)
        XCTAssertEqual(hidden.maxVisualX, Double(hidden.totalMovingMillis) + hidden.stripWidth, accuracy: 0.5)

        // Lines: no break where the auto-pause was, a break after the manual strip.
        let buckets = hidden.buildBuckets(viewport: .full, plotWidthPx: 1080)
        let afterAuto = buckets.first { $0.pauseKind == .none && $0.representativeRawIndex > auto.endRawIndex }!
        XCTAssertFalse(afterAuto.startsNewSegment)
        let afterManual = buckets.first { $0.pauseKind == .none && $0.representativeRawIndex > manual.endRawIndex }!
        XCTAssertTrue(afterManual.startsNewSegment)
        let shownBuckets = shown.buildBuckets(viewport: .full, plotWidthPx: 1080)
        XCTAssertTrue(shownBuckets.first { $0.pauseKind == .none && $0.representativeRawIndex > auto.endRawIndex }!.startsNewSegment)
    }

    func testTheLinesBreakAtEveryStripAndGapInBucketedAndDirectCharts() {
        let model = Ride()
            .move(10 * minute).pause(2 * minute, every: 2_000)
            .move(10 * minute).gap(5 * minute)
            .move(10 * minute)
            .model()
        for plotWidth in [64, 1080, 4_000] {
            let moving = model.buildBuckets(viewport: .full, plotWidthPx: plotWidth).filter { $0.pauseKind == .none }
            XCTAssertEqual(moving.filter(\.startsNewSegment).count, 2, "plot width \(plotWidth): one break after the pause, one after the gap")
        }
        let strip = model.pauseIntervals[0]
        let zoom = RideChartViewport.full.focusInterval(
            start: (strip.startVisualX - model.stripWidth) / model.maxVisualX,
            end: (strip.endVisualX + model.stripWidth) / model.maxVisualX
        )
        let direct = model.buildBuckets(viewport: zoom, plotWidthPx: 1080)
        XCTAssertTrue(direct.contains { $0.startsNewSegment && $0.pauseKind == .none })
    }

    func testAThinStripKeepsATapTargetOfAtLeast44pt() {
        let model = Ride().move(30 * minute).pause(10 * minute, every: 2_000).move(30 * minute).model()
        let strip = model.pauseIntervals[0]
        let chartWidthPt = 343.0
        let half = RideChartReadModel.pauseStripMinTapTarget * 0.5 / chartWidthPt * model.maxVisualX
        let center = (strip.startVisualX + strip.endVisualX) / 2
        XCTAssertNotNil(RideChartReadModel.pauseStrip(at: center, in: model.pauseIntervals, minHalfWidth: half))
        XCTAssertNotNil(RideChartReadModel.pauseStrip(at: center - half * 0.95, in: model.pauseIntervals, minHalfWidth: half))
        XCTAssertNotNil(RideChartReadModel.pauseStrip(at: center + half * 0.95, in: model.pauseIntervals, minHalfWidth: half))
        XCTAssertNil(RideChartReadModel.pauseStrip(at: center + half * 1.2, in: model.pauseIntervals, minHalfWidth: half))
        XCTAssertLessThan(width(strip), half * 2, "the strip is thinner than its target")
    }

    func testAn8hRideWith40PausesStillBuildsAndBucketsWithinTheFrameBudget() {
        let ride = Ride()
        for _ in 0..<40 { ride.move(11 * minute, every: 1_000).pause(minute, every: 1_000) }
        XCTAssertGreaterThan(ride.samples.count, 28_000)
        let start = Date()
        _ = ride.model()
        let hidden = ride.model(hideAutoPauses: true)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
        let bucketStart = Date()
        let buckets = hidden.buildBuckets(viewport: .full, plotWidthPx: 1080)
        XCTAssertLessThan(Date().timeIntervalSince(bucketStart), 0.25)
        XCTAssertLessThanOrEqual(buckets.count, RideChartReadModel.maxPlotBuckets + 2 * 40 + 1)
    }
}
