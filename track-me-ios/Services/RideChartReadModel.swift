import Foundation

/// TASK-419 / RIDE_EXPERIENCE_IMPLEMENTATION §1 — strict 3-way pause classification.
/// Only `.auto` qualifies for hiding under "Show auto-pauses".
nonisolated enum RidePauseKind: String, Equatable, Sendable {
    case none
    case auto
    case manual
    case unknown
}

/// Storage-agnostic sample used by the Ride Details chart read-model and unit tests.
nonisolated struct RideChartSample: Equatable, Sendable {
    let rawIndex: Int
    let timestampMillis: Int64
    let speedMps: Double
    let altitudeMeters: Double
    let cumulativeDistanceMeters: Double?
    let pauseKind: RidePauseKind

    var isPaused: Bool { pauseKind != .none }
}

/// One contiguous pause interval (even a 25-minute stop collapses into exactly one strip).
nonisolated struct RideChartPauseInterval: Identifiable, Equatable, Sendable {
    let kind: RidePauseKind
    let startRawIndex: Int
    let endRawIndex: Int
    let startTimestampMillis: Int64
    let endTimestampMillis: Int64
    let startVisualX: Double
    let endVisualX: Double

    var id: String { "\(kind.rawValue)-\(startRawIndex)-\(endRawIndex)" }
    var elapsedDurationMillis: Int64 { max(0, endTimestampMillis - startTimestampMillis) }
}

/// One GPS signal gap (> 25 s between samples outside an explicit pause).
nonisolated struct RideChartGapInterval: Identifiable, Equatable, Sendable {
    let startRawIndex: Int
    let endRawIndex: Int
    let startTimestampMillis: Int64
    let endTimestampMillis: Int64
    let startVisualX: Double
    let endVisualX: Double

    var id: String { "gap-\(startRawIndex)-\(endRawIndex)" }
}

/// One plot-width-bounded rendered bucket for the speed/pace & altitude series.
nonisolated struct RideChartBucket: Equatable, Sendable {
    let representativeRawIndex: Int
    let startVisualX: Double
    let endVisualX: Double
    let visualX: Double
    let speedMps: Double
    let minAltitude: Double
    let maxAltitude: Double
    let altitude: Double
    let pauseKind: RidePauseKind
}

/// Immutable viewport window shared between compact and full-screen Ride Details charts.
nonisolated struct RideChartViewport: Equatable, Sendable {
    static let minSpan: Double = 0.02
    static let full = RideChartViewport(startFraction: 0.0, endFraction: 1.0)

    let startFraction: Double
    let endFraction: Double

    var span: Double { max(Self.minSpan, endFraction - startFraction) }
    var isZoomed: Bool { startFraction > 0.001 || endFraction < 0.999 }

    func zoomIn(anchorFraction: Double? = nil) -> RideChartViewport {
        let anchor = min(max(anchorFraction ?? (startFraction + endFraction) * 0.5, startFraction), endFraction)
        let newSpan = max(Self.minSpan, span * 0.5)
        return centered(at: anchor, newSpan: newSpan)
    }

    func zoomOut(anchorFraction: Double? = nil) -> RideChartViewport {
        let anchor = min(max(anchorFraction ?? (startFraction + endFraction) * 0.5, startFraction), endFraction)
        let newSpan = min(1.0, span * 2.0)
        return centered(at: anchor, newSpan: newSpan)
    }

    func zoomed(toSpan newSpan: Double, anchorFraction: Double? = nil) -> RideChartViewport {
        let clampedSpan = min(max(newSpan, Self.minSpan), 1.0)
        let anchor = min(max(anchorFraction ?? (startFraction + endFraction) * 0.5, startFraction), endFraction)
        return centered(at: anchor, newSpan: clampedSpan)
    }

    func panBy(deltaFraction: Double) -> RideChartViewport {
        let currentSpan = min(max(span, Self.minSpan), 1.0)
        let newStart = min(max(startFraction + deltaFraction, 0.0), 1.0 - currentSpan)
        return RideChartViewport(startFraction: newStart, endFraction: newStart + currentSpan)
    }

    func focusInterval(start: Double, end: Double) -> RideChartViewport {
        let lo = min(max(min(start, end), 0.0), 1.0)
        let hi = min(max(max(start, end), 0.0), 1.0)
        if hi - lo < Self.minSpan {
            return centered(at: (lo + hi) * 0.5, newSpan: Self.minSpan)
        }
        return RideChartViewport(startFraction: lo, endFraction: hi)
    }

    private func centered(at anchor: Double, newSpan: Double) -> RideChartViewport {
        if newSpan >= 0.999 { return .full }
        let rel = min(max((anchor - startFraction) / span, 0.0), 1.0)
        let clampedStart = min(max(anchor - rel * newSpan, 0.0), 1.0 - newSpan)
        return RideChartViewport(startFraction: clampedStart, endFraction: clampedStart + newSpan)
    }
}

/// Time-indexed read model built once off the main thread per changed point array.
nonisolated struct RideChartReadModel: Sendable {
    static let gapThresholdMs: Int64 = 25_000
    static let visualPauseCapMs: Int64 = 12_000
    static let minPlotBuckets: Int = 64
    static let maxPlotBuckets: Int = 480
    private static let maxSampleDtMs: Int64 = 25_000
    private static let maxPlausibleSpeedMps: Double = 120.0

    let samples: [RideChartSample]
    let visualX: [Double]
    let movingMillis: [Int64]
    let elapsedMillis: [Int64]
    let maxVisualX: Double
    let pauseIntervals: [RideChartPauseInterval]
    let gapIntervals: [RideChartGapInterval]
    let totalMovingMillis: Int64
    let totalElapsedMillis: Int64
    let minSpeedKmh: Double
    let maxSpeedKmh: Double
    let minAltitude: Double
    let maxAltitude: Double

    var speedRangeKmh: Double { max(1.0, maxSpeedKmh - minSpeedKmh) }
    var altitudeRange: Double { max(1.0, maxAltitude - minAltitude) }

    /// False when no sample carries an altitude: every one is exactly 0.0 m, which is how a missing
    /// or non-finite altitude is stored. The chart then hides the altitude series and its legend
    /// chip instead of drawing a flat zero line (SCOPE_1.9.6 §4 "Ride Details polish" 3).
    var hasAltitudeData: Bool { ElevationGainStat.hasAltitudeData(samples.lazy.map(\.altitudeMeters)) }

    var isPlottable: Bool { samples.count >= 2 && maxVisualX > 0.0 }
    var autoPauseIntervals: [RideChartPauseInterval] { pauseIntervals.filter { $0.kind == .auto } }
    var nonAutoPauseIntervals: [RideChartPauseInterval] { pauseIntervals.filter { $0.kind != .auto } }

    func visiblePauseIntervals(showAutoPauses: Bool) -> [RideChartPauseInterval] {
        showAutoPauses ? pauseIntervals : nonAutoPauseIntervals
    }

    func domain(for viewport: RideChartViewport) -> (low: Double, high: Double) {
        let lo = min(max(viewport.startFraction, 0.0), 1.0) * maxVisualX
        let hi = min(max(viewport.endFraction, 0.0), 1.0) * maxVisualX
        return hi > lo ? (lo, hi) : (0.0, maxVisualX)
    }

    func fraction(forRawIndex rawIndex: Int) -> Double {
        guard let pos = findPosition(forRawIndex: rawIndex), maxVisualX > 0.0 else { return 0.0 }
        return min(max(visualX[pos] / maxVisualX, 0.0), 1.0)
    }

    func movingMillis(forRawIndex rawIndex: Int) -> Int64 {
        guard let pos = findPosition(forRawIndex: rawIndex) else { return 0 }
        return movingMillis[pos]
    }

    func elapsedMillis(forRawIndex rawIndex: Int) -> Int64 {
        guard let pos = findPosition(forRawIndex: rawIndex) else { return 0 }
        return elapsedMillis[pos]
    }

    func nearestRawIndex(forVisualX target: Double) -> Int {
        guard !samples.isEmpty else { return 0 }
        guard samples.count > 1 else { return samples[0].rawIndex }
        let clamped = min(max(target, 0.0), maxVisualX)
        var lo = 0
        var hi = visualX.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if visualX[mid] < clamped { lo = mid + 1 } else { hi = mid }
        }
        let best = (lo > 0 && abs(visualX[lo - 1] - clamped) <= abs(visualX[lo] - clamped)) ? lo - 1 : lo
        return samples[best].rawIndex
    }

    func visualX(forTimestamp timestampMillis: Int64) -> Double {
        guard !samples.isEmpty else { return 0.0 }
        if timestampMillis <= samples[0].timestampMillis { return visualX[0] }
        if timestampMillis >= samples[samples.count - 1].timestampMillis { return visualX[visualX.count - 1] }
        var lo = 0
        var hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].timestampMillis < timestampMillis { lo = mid + 1 } else { hi = mid }
        }
        if lo == 0 { return visualX[0] }
        let prev = samples[lo - 1]
        let curr = samples[lo]
        let span = max(1, curr.timestampMillis - prev.timestampMillis)
        let frac = Double(timestampMillis - prev.timestampMillis) / Double(span)
        return visualX[lo - 1] + frac * (visualX[lo] - visualX[lo - 1])
    }

    func pauseInterval(containing rawIndex: Int) -> RideChartPauseInterval? {
        pauseIntervals.first { rawIndex >= $0.startRawIndex && rawIndex <= $0.endRawIndex }
    }

    func buildBuckets(
        viewport: RideChartViewport,
        plotWidthPx: Int,
        includeRawIndex: Int? = nil
    ) -> [RideChartBucket] {
        guard isPlottable else { return [] }
        let maxBuckets = min(max(plotWidthPx, Self.minPlotBuckets), Self.maxPlotBuckets)
        let (domainLo, domainHi) = domain(for: viewport)
        let domainSpan = max(1.0, domainHi - domainLo)

        let startPos = lowerBoundVisualX(domainLo)
        let endPos = max(startPos, upperBoundVisualX(domainHi))
        let visibleCount = endPos - startPos + 1
        guard visibleCount > 0 else { return [] }

        let includePos = includeRawIndex.flatMap { findPosition(forRawIndex: $0) }.flatMap {
            ($0 >= startPos && $0 <= endPos) ? $0 : nil
        }

        if visibleCount <= maxBuckets {
            var direct: [RideChartBucket] = []
            direct.reserveCapacity(visibleCount)
            for i in startPos...endPos {
                let s = samples[i]
                direct.append(RideChartBucket(
                    representativeRawIndex: s.rawIndex,
                    startVisualX: visualX[i],
                    endVisualX: visualX[i],
                    visualX: visualX[i],
                    speedMps: s.speedMps,
                    minAltitude: s.altitudeMeters,
                    maxAltitude: s.altitudeMeters,
                    altitude: s.altitudeMeters,
                    pauseKind: s.pauseKind
                ))
            }
            return direct
        }

        var result: [RideChartBucket] = []
        result.reserveCapacity(maxBuckets + 1)

        var bucketIdx = -1
        var bStartPos = startPos
        var bMinAlt = Double.infinity
        var bMaxAlt = -Double.infinity
        var bWeightedSpeedSum = 0.0
        var bMovingWeightMs = 0.0
        var bDistMovingMs = 0.0
        var bRawSpeedSum = 0.0
        var bCount = 0
        var bAltSum = 0.0
        var bFirstDist: Double? = nil
        var bLastDist: Double? = nil
        var bPauseKind: RidePauseKind = .none
        var bRepRawIndex = samples[startPos].rawIndex

        func flush(endInclusive: Int) {
            guard bCount > 0 else { return }
            let bStartX = visualX[bStartPos]
            let bEndX = visualX[endInclusive]
            let distDelta: Double? = {
                guard let first = bFirstDist, let last = bLastDist, last > first else { return nil }
                return last - first
            }()
            let movingDeltaSec = (distDelta != nil ? bDistMovingMs : bMovingWeightMs) / 1_000.0
            let speed: Double
            if let distDelta, movingDeltaSec > 0.05 {
                speed = min(max(distDelta / movingDeltaSec, 0.0), Self.maxPlausibleSpeedMps)
            } else if bMovingWeightMs > 0.0 {
                speed = min(max(bWeightedSpeedSum / bMovingWeightMs, 0.0), Self.maxPlausibleSpeedMps)
            } else {
                speed = min(max(bRawSpeedSum / Double(bCount), 0.0), Self.maxPlausibleSpeedMps)
            }
            result.append(RideChartBucket(
                representativeRawIndex: bRepRawIndex,
                startVisualX: bStartX,
                endVisualX: bEndX,
                visualX: (bStartX + bEndX) * 0.5,
                speedMps: speed,
                minAltitude: bMinAlt,
                maxAltitude: bMaxAlt,
                altitude: bAltSum / Double(bCount),
                pauseKind: bPauseKind
            ))
        }

        for i in startPos...endPos {
            let s = samples[i]
            let scaled = ((visualX[i] - domainLo) / domainSpan) * Double(maxBuckets - 1)
            let rawBucket = min(max(Int(scaled.rounded()), 0), maxBuckets - 1)
            let forceNew = bucketIdx != -1 && (rawBucket != bucketIdx || s.pauseKind != bPauseKind)
            if forceNew {
                flush(endInclusive: i - 1)
                bCount = 0
                bStartPos = i
                bMinAlt = .infinity
                bMaxAlt = -.infinity
                bWeightedSpeedSum = 0.0
                bMovingWeightMs = 0.0
                bDistMovingMs = 0.0
                bRawSpeedSum = 0.0
                bAltSum = 0.0
                bFirstDist = nil
                bLastDist = nil
            }
            if bCount == 0 {
                bStartPos = i
                bPauseKind = s.pauseKind
                bRepRawIndex = s.rawIndex
            }
            bucketIdx = rawBucket
            bCount += 1
            if s.altitudeMeters < bMinAlt { bMinAlt = s.altitudeMeters }
            if s.altitudeMeters > bMaxAlt { bMaxAlt = s.altitudeMeters }
            bAltSum += s.altitudeMeters
            bRawSpeedSum += s.speedMps
            if i == includePos { bRepRawIndex = s.rawIndex }
            if i > startPos {
                let rawDt = samples[i].timestampMillis - samples[i - 1].timestampMillis
                let dt = min(max(rawDt, 0), Self.maxSampleDtMs)
                if !s.isPaused && !samples[i - 1].isPaused && dt > 0 {
                    let dtDouble = Double(dt)
                    bWeightedSpeedSum += s.speedMps * dtDouble
                    bMovingWeightMs += dtDouble
                    if bFirstDist != nil {
                        bDistMovingMs += dtDouble
                    }
                }
            }
            if let d = s.cumulativeDistanceMeters, d.isFinite {
                if bFirstDist == nil { bFirstDist = d }
                bLastDist = d
            }
        }
        flush(endInclusive: endPos)
        return result
    }

    private func findPosition(forRawIndex rawIndex: Int) -> Int? {
        if rawIndex >= 0 && rawIndex < samples.count && samples[rawIndex].rawIndex == rawIndex {
            return rawIndex
        }
        var lo = 0
        var hi = samples.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let v = samples[mid].rawIndex
            if v < rawIndex { lo = mid + 1 }
            else if v > rawIndex { hi = mid - 1 }
            else { return mid }
        }
        return nil
    }

    private func lowerBoundVisualX(_ target: Double) -> Int {
        var lo = 0
        var hi = visualX.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if visualX[mid] < target { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func upperBoundVisualX(_ target: Double) -> Int {
        var lo = 0
        var hi = visualX.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if visualX[mid] > target { hi = mid - 1 } else { lo = mid }
        }
        return lo
    }

    static let empty = RideChartReadModel(
        samples: [],
        visualX: [],
        movingMillis: [],
        elapsedMillis: [],
        maxVisualX: 0,
        pauseIntervals: [],
        gapIntervals: [],
        totalMovingMillis: 0,
        totalElapsedMillis: 0,
        minSpeedKmh: 0,
        maxSpeedKmh: 1,
        minAltitude: 0,
        maxAltitude: 1
    )

    static func build(
        samples rawSamples: [RideChartSample],
        rideStartMillis: Int64? = nil
    ) -> RideChartReadModel {
        guard !rawSamples.isEmpty else { return .empty }
        let n = rawSamples.count
        let originTs = rideStartMillis ?? rawSamples[0].timestampMillis
        var visualX = [Double](repeating: 0, count: n)
        var movingMillis = [Int64](repeating: 0, count: n)
        var elapsedMillis = [Int64](repeating: 0, count: n)
        var gaps: [RideChartGapInterval] = []

        var rawMinSpeed = rawSamples[0].speedMps * 3.6
        var rawMaxSpeed = rawMinSpeed
        var rawMinAlt = rawSamples[0].altitudeMeters
        var rawMaxAlt = rawMinAlt
        elapsedMillis[0] = max(0, rawSamples[0].timestampMillis - originTs)

        var curVisualX = 0.0
        var curMovingMs: Int64 = 0
        for i in 1..<n {
            let prev = rawSamples[i - 1]
            let curr = rawSamples[i]
            let dt = max(0, curr.timestampMillis - prev.timestampMillis)
            elapsedMillis[i] = max(0, curr.timestampMillis - originTs)

            let sKmh = curr.speedMps * 3.6
            if sKmh < rawMinSpeed { rawMinSpeed = sKmh }
            if sKmh > rawMaxSpeed { rawMaxSpeed = sKmh }
            if curr.altitudeMeters < rawMinAlt { rawMinAlt = curr.altitudeMeters }
            if curr.altitudeMeters > rawMaxAlt { rawMaxAlt = curr.altitudeMeters }

            if prev.isPaused || curr.isPaused {
                curVisualX += Double(min(dt, Self.visualPauseCapMs))
            } else if dt > Self.gapThresholdMs {
                let xStart = curVisualX
                curVisualX += Double(Self.visualPauseCapMs)
                gaps.append(RideChartGapInterval(
                    startRawIndex: prev.rawIndex,
                    endRawIndex: curr.rawIndex,
                    startTimestampMillis: prev.timestampMillis,
                    endTimestampMillis: curr.timestampMillis,
                    startVisualX: xStart,
                    endVisualX: curVisualX
                ))
            } else {
                curVisualX += Double(dt)
                curMovingMs += dt
            }
            visualX[i] = curVisualX
            movingMillis[i] = curMovingMs
        }

        var pauses: [RideChartPauseInterval] = []
        var runStart = -1
        var runKind: RidePauseKind = .none
        func flushPause(endPos: Int) {
            guard runStart >= 0, runKind != .none else { return }
            let endSample = rawSamples[endPos]
            let endTs = (endPos + 1 < n) ? rawSamples[endPos + 1].timestampMillis : endSample.timestampMillis
            let endX = (endPos + 1 < n) ? visualX[endPos + 1] : visualX[endPos]
            pauses.append(RideChartPauseInterval(
                kind: runKind,
                startRawIndex: rawSamples[runStart].rawIndex,
                endRawIndex: endSample.rawIndex,
                startTimestampMillis: rawSamples[runStart].timestampMillis,
                endTimestampMillis: endTs,
                startVisualX: visualX[runStart],
                endVisualX: max(endX, visualX[runStart])
            ))
            runStart = -1
            runKind = .none
        }

        for i in 0..<n {
            let kind = rawSamples[i].pauseKind
            if kind != runKind {
                flushPause(endPos: i - 1)
                if kind != .none {
                    runStart = i
                    runKind = kind
                }
            }
        }
        flushPause(endPos: n - 1)

        let speedPad = max(rawMaxSpeed - rawMinSpeed, 1.0) * 0.1
        let altPad = max(rawMaxAlt - rawMinAlt, 1.0) * 0.1

        return RideChartReadModel(
            samples: rawSamples,
            visualX: visualX,
            movingMillis: movingMillis,
            elapsedMillis: elapsedMillis,
            maxVisualX: max(1.0, curVisualX),
            pauseIntervals: pauses,
            gapIntervals: gaps,
            totalMovingMillis: curMovingMs,
            totalElapsedMillis: elapsedMillis.last ?? 0,
            minSpeedKmh: rawMinSpeed - speedPad,
            maxSpeedKmh: rawMaxSpeed + speedPad,
            minAltitude: rawMinAlt - altPad,
            maxAltitude: rawMaxAlt + altPad
        )
    }

    @MainActor
    static func snapshotSamples(from points: [GPSPoint]) -> [RideChartSample] {
        points.enumerated().map { index, point in
            let kind: RidePauseKind
            if point.isConfirmedAutoPause {
                kind = .auto
            } else if point.isManualPauseBoundary {
                kind = .manual
            } else if point.isUnknownPauseOrigin {
                kind = .unknown
            } else {
                kind = .none
            }
            let tsMs = Int64((point.timestamp.timeIntervalSince1970 * 1_000.0).rounded())
            return RideChartSample(
                rawIndex: index,
                timestampMillis: tsMs,
                speedMps: point.speed.isFinite ? max(0.0, point.speed) : 0.0,
                altitudeMeters: point.altitude.isFinite ? point.altitude : 0.0,
                cumulativeDistanceMeters: point.cumulativeDistanceMeters.flatMap { $0.isFinite ? $0 : nil },
                pauseKind: kind
            )
        }
    }
}

nonisolated func formatInspectionDuration(_ durationMillis: Int64) -> String {
    let totalSeconds = max(0, durationMillis / 1_000)
    let hours = totalSeconds / 3_600
    let minutes = (totalSeconds % 3_600) / 60
    let seconds = totalSeconds % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, seconds)
    } else {
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

/// TASK-444: Ride Details shows elevation gain as "—", not "0 m", when the ride has no altitude
/// data. "No altitude data" is the test that hides the chart's altitude line: every altitude is
/// 0 m, which is what a fix without altitude records. Android: `ElevationGainStat`.
nonisolated enum ElevationGainStat {
    static let unavailableText = "—"

    static func hasAltitudeData<S: Sequence>(_ altitudes: S) -> Bool where S.Element == Double {
        altitudes.contains { $0 != 0 }
    }

    /// Until the points are read (nil) the figure shows, as it did before this change.
    static func showsFigure(hasAltitudeData: Bool?) -> Bool { hasAltitudeData ?? true }
}
