import Foundation

/// TASK-422: My Progress → Run / Walk. Every award each persona holds, with the activity that earned
/// it. A personal best stays listed on the day it was earned after it is beaten; the current record is
/// labelled by `EarnedAchievement.isCurrentRecord`. The twin of Android's `RunWalkRecords`.
nonisolated enum RunWalkRecords {

    struct Entry: Equatable, Identifiable {
        let rideKey: String
        let award: EarnedAchievement
        var id: String { "\(rideKey)-\(award.type.rawValue)" }
    }

    struct Section: Equatable, Identifiable {
        let persona: RidePersona
        let entries: [Entry]
        var id: RidePersona { persona }
    }

    /// One stored Run or Walk, with its fastest efforts timed if it holds a fastest award.
    struct Ride {
        let facts: AchievementRide
        let earnedJson: String?
    }

    /// Run, then Walk; a persona with nothing is left out. Within one, types in presentation order;
    /// within a type, the current record first, then the newest. Only claims the ride as stored now
    /// still supports, through the same `AwardShelf` Ride Details uses, so the two never disagree.
    static func sections(_ rides: [Ride], achievements: Bool, fastestSplits: Bool) -> [Section] {
        guard achievements else { return [] }
        let entries = rides.flatMap { ride in
            AwardShelf.shown(earnedJson: ride.earnedJson, ride: ride.facts, achievements: achievements, fastestSplits: fastestSplits)
                .map { Entry(rideKey: ride.facts.rideKey, award: $0) }
        }
        func precedes(_ a: Entry, _ b: Entry) -> Bool {
            if a.award.type != b.award.type { return a.award.type.presentationOrder < b.award.type.presentationOrder }
            if a.award.isCurrentRecord != b.award.isCurrentRecord { return a.award.isCurrentRecord }
            return a.award.earnedAtEpochMillis > b.award.earnedAtEpochMillis
        }
        return [RidePersona.run, .walk].compactMap { persona in
            let mine = entries.filter { $0.award.persona == persona }.sorted(by: precedes)
            return mine.isEmpty ? nil : Section(persona: persona, entries: mine)
        }
    }
}
