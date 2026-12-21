import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `RunWalkRecordsTest`.
final class RunWalkRecordsTests: XCTestCase {

    private let all = AchievementType.evaluated(fastestSplits: true)

    private func award(_ type: AchievementType, _ persona: RidePersona, at: Int64,
                       previousBest: Double? = nil, current: Bool = false) -> EarnedAchievement {
        EarnedAchievement(type: type, persona: persona, value: 1, previousBest: previousBest, earnedAtEpochMillis: at,
                          isCurrentRecord: current)
    }

    private func ride(_ key: String, _ persona: RidePersona, _ distance: Double, _ awards: [EarnedAchievement]) -> RunWalkRecords.Ride {
        RunWalkRecords.Ride(
            facts: AchievementRide(rideKey: key, startedAtEpochMillis: Int64(key)! * 1_000, persona: persona,
                                   source: RideSource.recorded, distanceMeters: distance, movingMillis: 3_600_000),
            earnedJson: AchievementCodec.encode(awards, evaluated: all)
        )
    }

    private var history: [RunWalkRecords.Ride] {
        [ride("1", .run, 6_000, [award(.first5K, .run, at: 1_000)]),
         ride("2", .run, 7_000, [award(.longestDistance, .run, at: 2_000, previousBest: 6_000)]),
         ride("3", .run, 8_000, [award(.longestDistance, .run, at: 3_000, previousBest: 7_000, current: true)]),
         ride("4", .walk, 5_100, [award(.first5K, .walk, at: 4_000)])]
    }

    func testRunThenWalkTypesInOrderTheCurrentRecordBeforeTheBeatenOne() {
        let sections = RunWalkRecords.sections(history, achievements: true, fastestSplits: false)

        XCTAssertEqual(sections.map(\.persona), [.run, .walk])
        XCTAssertEqual(sections[0].entries.map(\.rideKey), ["1", "3", "2"])
        XCTAssertEqual(sections[0].entries.map(\.award.type), [.first5K, .longestDistance, .longestDistance])
        XCTAssertEqual(sections[1].entries.map(\.rideKey), ["4"])
    }

    func testAPersonaWithNothingIsLeftOutAndNothingShowsWhileSwitchedOff() {
        let runsOnly = history.filter { $0.facts.persona == .run }

        XCTAssertEqual(RunWalkRecords.sections(runsOnly, achievements: true, fastestSplits: false).map(\.persona), [.run])
        XCTAssertTrue(RunWalkRecords.sections(history, achievements: false, fastestSplits: false).isEmpty)
    }

    func testAClaimTheStoredRideNoLongerSupportsIsNotListed() {
        let trimmedWalk = ride("4", .walk, 4_900, [award(.first5K, .walk, at: 4_000)])

        let sections = RunWalkRecords.sections(Array(history.dropLast()) + [trimmedWalk], achievements: true, fastestSplits: false)

        XCTAssertEqual(sections.map(\.persona), [.run])
    }

    func testOnlyRidesHoldingAFastestAwardNeedTheirPoints() {
        XCTAssertTrue(AwardShelf.needsTiming(AchievementCodec.encode([award(.fastest1K, .run, at: 1, previousBest: 300_000)], evaluated: all)))
        XCTAssertFalse(AwardShelf.needsTiming(history[0].earnedJson))
        XCTAssertFalse(AwardShelf.needsTiming(nil))
    }
}
