import Foundation

/// One recorded fix, reduced to what timing a distance needs.
nonisolated struct EffortSample: Equatable, Sendable {
    var timestampMillis: Int64
    /// The recorder's own running distance. Nil on rides from before it was stored.
    var cumulativeDistanceMeters: Double?
    /// Paused, or a manual pause boundary.
    var isPauseBoundary = false
}

/// TASK-422 / R5: the fastest continuous `targetMeters` anywhere in an activity. The twin of
/// Android's `FastestEffort`.
///
/// This is not the fastest split. A split starts at a kilometre mark; a personal best can start
/// anywhere, so this slides a window over the recording and interpolates where it is crossed.
/// Elapsed time is a piecewise-linear function of distance, so the fastest window always has one end
/// on a recorded fix. Checking every fix as a start and as an end is therefore exact.
///
/// A window must lie inside one stretch of trustworthy recording. A pause, a gap, a backwards step or
/// an impossible jump ends the stretch, because time or distance across it was not observed. Every
/// doubt costs the rider a record rather than inventing one.
nonisolated enum FastestEffort {

    /// The point at which Tracking V2 itself stops claiming a path between two fixes.
    static let maxSampleGapMillis: Int64 = 15_000

    /// One noisy second can double a walker's apparent speed, so a single leg gets twice the
    /// persona's ceiling before it counts as a jump. The whole window has to respect the ceiling.
    private static let legSpeedTolerance = 2.0

    static func fastestMillis(_ samples: [EffortSample], targetMeters: Double, persona: RidePersona) -> Int64? {
        guard targetMeters > 0 else { return nil }
        let ceiling = RideGaps.maxPlausibleSpeedMetersPerSecond(for: persona)
        let shortestPlausibleMillis = targetMeters / ceiling * 1_000

        return trustworthyRuns(samples, maxLegSpeed: ceiling * legSpeedTolerance)
            .compactMap { fastest(within: $0, target: targetMeters, floorMillis: shortestPlausibleMillis) }
            .min()
            .map { Int64($0.rounded()) }
    }

    private struct Fix {
        let millis: Int64
        let meters: Double
    }

    private static func trustworthyRuns(_ samples: [EffortSample], maxLegSpeed: Double) -> [[Fix]] {
        var runs: [[Fix]] = []
        var run: [Fix] = []
        func close() {
            if run.count > 1 { runs.append(run) }
            run = []
        }
        for sample in samples {
            guard !sample.isPauseBoundary, let meters = sample.cumulativeDistanceMeters, meters.isFinite else {
                close()
                continue
            }
            if let previous = run.last {
                let legMillis = sample.timestampMillis - previous.millis
                let legMeters = meters - previous.meters
                if legMillis == 0 && legMeters == 0 { continue }
                let broken = legMillis <= 0 || legMillis > maxSampleGapMillis || legMeters < 0
                    || legMeters / (Double(legMillis) / 1_000) > maxLegSpeed
                if broken { close() }
            }
            run.append(Fix(millis: sample.timestampMillis, meters: meters))
        }
        close()
        return runs
    }

    private static func fastest(within run: [Fix], target: Double, floorMillis: Double) -> Double? {
        guard let first = run.first, let last = run.last, last.meters - first.meters >= target else { return nil }
        var best: Double?
        func offer(_ millis: Double) {
            if millis >= floorMillis && millis < (best ?? .infinity) { best = millis }
        }

        // Windows that start on a fix: find the first fix at or past the finish.
        var end = 0
        for start in run.indices {
            let finish = run[start].meters + target
            while end < run.count && run[end].meters < finish { end += 1 }
            if end == run.count { break }
            offer(millis(in: run, after: end - 1, crossing: finish) - Double(run[start].millis))
        }
        // Windows that end on a fix: find the last fix at or before the start line, so that time
        // spent standing on the line before setting off is not charged to the effort.
        var start = 0
        for finish in run.indices {
            let line = run[finish].meters - target
            if line < first.meters { continue }
            while start + 1 < run.count && run[start + 1].meters <= line { start += 1 }
            offer(Double(run[finish].millis) - millis(in: run, after: start, crossing: line))
        }
        return best
    }

    /// When `meters` was crossed, between fix `index` and the one after it.
    private static func millis(in run: [Fix], after index: Int, crossing meters: Double) -> Double {
        let from = run[index], to = run[index + 1]
        let fraction = to.meters > from.meters ? (meters - from.meters) / (to.meters - from.meters) : 0
        return Double(from.millis) + Double(to.millis - from.millis) * fraction
    }
}
