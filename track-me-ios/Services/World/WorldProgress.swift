import Foundation

// TASK-457 inside TASK-456 (1.9.8 spike, draft only): the World progress model.
// Data comes from `world-checkpoints-v1.json`, a verbatim copy of
// `.ai/context/home-world-1.9.8/world-data/checkpoints.json`; the rules are proved by the shared
// `world-progress-vectors-v1.json` (copy of `world-data/test-vectors.json`), the same on Android.

/// The world's fixed layout: levels, checkpoints, the Launch Station and the cairn rule.
struct WorldCatalog: Equatable, Decodable {
    struct Level: Equatable, Decodable {
        let level: Int
        let minMinutes: Double
        let region: String
        let nameKey: String
    }

    struct Checkpoint: Equatable, Decodable {
        let id: String
        let index: Int
        let minutes: Double
        let region: String
        let gateLevel: Int?
    }

    struct LaunchStation: Equatable, Decodable {
        let id: String
        let unlocksAtMinutes: Double
    }

    struct CairnRule: Equatable, Decodable {
        let everyMinutes: Double
        let onlyOnSegmentsLongerThan: Double
    }

    struct WeeklyGoal: Equatable, Decodable {
        let `default`: Int
        let min: Int
        let max: Int
    }

    let version: Int
    let levels: [Level]
    let checkpoints: [Checkpoint]
    let launchStation: LaunchStation
    let cairns: CairnRule
    let weeklyGoal: WeeklyGoal

    enum LoadError: Error, Equatable {
        case missing
        case invalid(String)
    }

    static func decode(_ data: Data) throws -> WorldCatalog {
        let catalog = try JSONDecoder().decode(WorldCatalog.self, from: data)
        guard !catalog.levels.isEmpty, catalog.checkpoints.first?.minutes == 0 else {
            throw LoadError.invalid("needs levels and a checkpoint at 0 minutes")
        }
        guard zip(catalog.checkpoints, catalog.checkpoints.dropFirst()).allSatisfy({ $0.minutes < $1.minutes }),
              zip(catalog.levels, catalog.levels.dropFirst()).allSatisfy({ $0.minMinutes < $1.minMinutes }) else {
            throw LoadError.invalid("checkpoints and levels must be in strictly increasing order")
        }
        guard catalog.cairns.everyMinutes > 0 else { throw LoadError.invalid("cairn spacing must be positive") }
        return catalog
    }

    static func bundled(in bundle: Bundle = .main) throws -> WorldCatalog {
        guard let url = bundle.url(forResource: "world-checkpoints-v1", withExtension: "json") else {
            throw LoadError.missing
        }
        return try decode(Data(contentsOf: url))
    }
}

/// Where a rider stands in the world after `minutes` moving minutes (any trip mode).
struct WorldProgress: Equatable {
    let minutes: Double
    /// Checkpoints with `minutes <= m`. The Marina (0) counts from day 0.
    let checkpointsDone: Int
    let of: Int
    let lastDone: String
    /// First checkpoint with `minutes > m`; nil at the Summit.
    let next: String?
    let minutesToNext: Double?
    let level: Int
    let region: String
    /// Next cairn after `m`, only inside segments longer than the cairn rule's limit.
    let nextCairnAt: Double?
    let minutesToCairn: Double?
    /// The Launch Station unlocks at the Summit; it isn't a checkpoint.
    let launchReady: Bool
}

extension WorldCatalog {
    func progress(atMinutes rawMinutes: Double) -> WorldProgress {
        let m = rawMinutes.isFinite ? max(0, rawMinutes) : 0
        let done = checkpoints.filter { $0.minutes <= m }
        let last = done.last ?? checkpoints[0]
        let next = checkpoints.first { $0.minutes > m }
        let level = levels.last { $0.minMinutes <= m } ?? levels[0]

        var nextCairnAt: Double?
        if let next, next.minutes - last.minutes > cairns.onlyOnSegmentsLongerThan {
            // Cairns sit every `everyMinutes` after the segment's start, strictly before its end.
            let step = cairns.everyMinutes
            let k = ((m - last.minutes) / step).rounded(.down) + 1
            let candidate = last.minutes + k * step
            if candidate < next.minutes { nextCairnAt = candidate }
        }

        return WorldProgress(
            minutes: m,
            checkpointsDone: done.count,
            of: checkpoints.count,
            lastDone: last.id,
            next: next?.id,
            minutesToNext: next.map { $0.minutes - m },
            level: level.level,
            region: level.region,
            nextCairnAt: nextCairnAt,
            minutesToCairn: nextCairnAt.map { $0 - m },
            launchReady: m >= launchStation.unlocksAtMinutes
        )
    }

    /// Checkpoints crossed by a trip from `a` to `b` minutes: `a < minutes <= b`, in order.
    func crossed(from a: Double, to b: Double) -> [String] {
        guard a.isFinite, b.isFinite, b > a else { return [] }
        return checkpoints.filter { $0.minutes > a && $0.minutes <= b }.map(\.id)
    }
}
