import Foundation

/// The pacing of a recap video (SCOPE_1.9.8 §13 "Shots and timing"), ported from the prototype's
/// `buildTimeline` in `.ai/context/recap-video/prototype/index.html`, and identical to Android's
/// `RecapTimeline`, so both apps and the prototype cut the same video from the same trips.
enum RecapTimeline {
    static let maxSeconds = 50.0
    static let introSeconds = 2.6
    static let outroSeconds = 5.0
    static let overviewSeconds = 1.95
    static let minSpeedScale = 0.55

    /// Trips of this length or more get their own route draw; shorter ones are city route cards.
    static let ownDrawMinKm = 15.0

    /// Seconds for the shots between the intro and the outro.
    static let budgetSeconds = maxSeconds - introSeconds - outroSeconds

    /// One trip as the planner sees it. `rank` orders trips for the last resort in the pacing
    /// rules (0 = most important); the selection step (longest and most varied, TASK-465) sets it.
    struct TripInput: Equatable {
        let km: Double
        let rank: Int
    }

    struct TripShot: Equatable {
        /// Index into the input list.
        let tripIndex: Int
        let flyStart: Double
        let drawStart: Double
        let drawEnd: Double
        let holdEnd: Double
    }

    struct OverviewShot: Equatable {
        let afterTripIndex: Int
        let start: Double
        let end: Double
    }

    struct Plan: Equatable {
        let trips: [TripShot]
        let overviews: [OverviewShot]
        /// Input indices that are not drawn, only counted in the totals ("+3 more trips").
        let countedOnly: [Int]
        let speedScale: Double
        let outroStart: Double
        let durationSeconds: Double
    }

    private struct Beats {
        let fly: Double
        let draw: Double
        let hold: Double
        var total: Double { fly + draw + hold }
        func scaled(_ s: Double) -> Beats { Beats(fly: fly * s, draw: draw * s, hold: hold * s) }
    }

    private static func beatsFor(km: Double, isFirst: Bool) -> Beats {
        if km < ownDrawMinKm {
            return Beats(fly: isFirst ? 0 : 0.9, draw: 1.6, hold: 0.7)
        }
        return Beats(fly: isFirst ? 0 : 0.95, draw: min(3.0, max(1.8, 1.35 + 0.55 * log10(km))), hold: 0.6)
    }

    static func plan(_ trips: [TripInput]) -> Plan {
        precondition(!trips.isEmpty, "A recap needs at least one trip")
        // Rule 3 (last resort): draw only the top trips, keeping their order in time.
        var drawn = Array(trips.indices)
        while true {
            let attempt = plan(trips, drawn: drawn)
            if attempt.durationSeconds <= maxSeconds + 1e-9 || drawn.count == 1 {
                let counted = trips.indices.filter { !drawn.contains($0) }
                return Plan(trips: attempt.trips, overviews: attempt.overviews, countedOnly: counted,
                            speedScale: attempt.speedScale, outroStart: attempt.outroStart, durationSeconds: attempt.durationSeconds)
            }
            // Kotlin's maxBy keeps the first of equal ranks; so does this.
            var leastImportant = drawn[0]
            for index in drawn where trips[index].rank > trips[leastImportant].rank { leastImportant = index }
            drawn.removeAll { $0 == leastImportant }
        }
    }

    private static func plan(_ trips: [TripInput], drawn: [Int]) -> Plan {
        let base = drawn.enumerated().map { order, index in beatsFor(km: trips[index].km, isFirst: order == 0) }
        // An overview after every third trip, never after the last one.
        var overviewAfter = drawn.indices.map { order in (order + 1) % 3 == 0 && order < drawn.count - 1 }
        func total(_ beats: [Beats]) -> Double {
            beats.reduce(0) { $0 + $1.total } + Double(overviewAfter.filter { $0 }.count) * overviewSeconds
        }

        // Rule 1: the overviews drop first, the latest one first.
        while total(base) > budgetSeconds, let last = overviewAfter.lastIndex(of: true) {
            overviewAfter[last] = false
        }
        // Rule 2: then every trip speeds up, to 55% at the most.
        let over = total(base) - budgetSeconds
        let scale = over > 0 ? max(minSpeedScale, 1 - over / base.reduce(0) { $0 + $1.total }) : 1.0
        let scaled = base.map { $0.scaled(scale) }

        var tripShots: [TripShot] = []
        var overviews: [OverviewShot] = []
        var t = introSeconds
        for (order, index) in drawn.enumerated() {
            let b = scaled[order]
            let drawStart = t + b.fly
            let drawEnd = drawStart + b.draw
            let holdEnd = drawEnd + b.hold
            tripShots.append(TripShot(tripIndex: index, flyStart: t, drawStart: drawStart, drawEnd: drawEnd, holdEnd: holdEnd))
            t = holdEnd
            if overviewAfter[order] {
                overviews.append(OverviewShot(afterTripIndex: index, start: t, end: t + overviewSeconds))
                t += overviewSeconds
            }
        }
        return Plan(trips: tripShots, overviews: overviews, countedOnly: [], speedScale: scale,
                    outroStart: t, durationSeconds: t + outroSeconds)
    }
}
