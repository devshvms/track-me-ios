import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `AchievementTest`.
final class AchievementTests: XCTestCase {

    private let all = AchievementType.evaluated(fastestSplits: true)

    private func ride(
        _ distance: Double = 6_000, moving: Int64? = 3_000_000, key: String = "a", at: Int64 = 1,
        persona: RidePersona = .walk, source: String = RideSource.recorded
    ) -> AchievementRide {
        AchievementRide(rideKey: key, startedAtEpochMillis: at, persona: persona, source: source,
                        distanceMeters: distance, movingMillis: moving)
    }

    private func award(_ type: AchievementType, previousBest: Double? = nil) -> EarnedAchievement {
        EarnedAchievement(type: type, persona: .walk, value: 6_000, previousBest: previousBest, earnedAtEpochMillis: 1)
    }

    func testClaimStopsHoldingWhenTheStoredRideNoLongerSupportsIt() {
        XCTAssertTrue(award(.first5K).holds(for: ride(5_000)))
        XCTAssertFalse(award(.first5K).holds(for: ride(4_999.9)))
        XCTAssertTrue(award(.longestDistance, previousBest: 5_500).holds(for: ride(5_600)))
        XCTAssertFalse(award(.longestDistance, previousBest: 5_500).holds(for: ride(5_500)))
        XCTAssertFalse(award(.longestMovingTime, previousBest: 1_000).holds(for: ride(moving: nil)))
        XCTAssertFalse(award(.fastest1K, previousBest: 300_000).holds(for: ride()))
        XCTAssertFalse(award(.first5K).holds(for: ride(persona: .run)))
        XCTAssertFalse(award(.first5K).holds(for: ride(source: RideSource.imported)))
    }

    func testDeletingTheHolderGivesTheRecordBackAndRestoringReturnsTheOriginalAnswer() {
        let first = ride(3_000, key: "a", at: 1)
        let best = ride(4_500, key: "b", at: 2)
        let later = ride(4_000, key: "c", at: 3)
        let before = AchievementLedger.derive([first, best, later], fastestSplits: true)
        XCTAssertNil(before.earnedByRide["c"])

        var deleted = best
        deleted.pendingDelete = true
        let afterDelete = AchievementLedger.derive([first, deleted, later], fastestSplits: true)
        XCTAssertEqual(afterDelete.earnedByRide["c"]?.first?.previousBest, 3_000)
        XCTAssertEqual(AchievementLedger.derive([later, first, best], fastestSplits: true), before)
    }

    func testUnusableFiguresNeitherEarnNorPoisonARecord() {
        let book = AchievementLedger.derive([
            ride(.nan, moving: 0, key: "a", at: 1), ride(.infinity, moving: nil, key: "b", at: 2),
            ride(3_000, moving: 60_000, key: "c", at: 3),
        ], fastestSplits: true)
        XCTAssertTrue(book.earnedByRide.isEmpty)
        XCTAssertEqual(Set(book.currentHolders.map(\.rideKey)), ["c"])
    }

    func testCodecStoresNothingForNothingAndSurvivesDamagedInput() {
        XCTAssertNil(AchievementCodec.encode([], evaluated: all))
        for bad in [nil, "", "  ", "{", "[]", "null", "{}", #"{"schemaVersion":1}"#, #"{"schemaVersion":"x","awards":3}"#] {
            XCTAssertEqual(AchievementCodec.decode(bad), [], bad ?? "nil")
        }
        let damaged = #"{"schemaVersion":1,"awards":[7,{"type":"first_5k"},{"type":"longest_distance","persona":"WALK","value":9,"earnedAt":1}]}"#
        XCTAssertEqual(AchievementCodec.decode(damaged), [])
        XCTAssertEqual(
            AchievementCodec.decode(AchievementCodec.encode([award(.first5K)], evaluated: all, existingJson: "{")), [award(.first5K)]
        )
    }

    func testReevaluatingToNothingClearsThisBuildsAwardsButKeepsANewerBuilds() throws {
        let ours = AchievementCodec.encode([award(.first5K)], evaluated: all)
        XCTAssertNil(AchievementCodec.encode([], evaluated: all, existingJson: ours))
        let mixed = #"{"schemaVersion":1,"awards":[{"type":"first_5k","persona":"WALK","value":6000,"earnedAt":1},{"type":"later_type"}]}"#
        let cleared = try XCTUnwrap(AchievementCodec.encode([], evaluated: all, existingJson: mixed))
        XCTAssertTrue(cleared.contains("later_type"))
        XCTAssertFalse(cleared.contains("first_5k"))
    }

    func testAwardsLeadInTheOrderProductDecided() {
        // SCOPE_1.9.6 §4: the first one an activity earned leads Ride Details and is its card default.
        XCTAssertEqual(
            AchievementType.allCases,
            [.first10K, .first5K, .fastest5K, .fastest1K, .longestDistance, .longestMovingTime]
        )
    }
}
