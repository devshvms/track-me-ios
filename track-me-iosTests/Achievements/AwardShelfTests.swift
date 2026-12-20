import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `AwardShelfTest`.
final class AwardShelfTests: XCTestCase {

    private let all = AchievementType.evaluated(fastestSplits: true)

    private func run(distance: Double = 10_200, moving: Int64 = 3_600_000, fastest1K: Int64? = 280_000) -> AchievementRide {
        var ride = AchievementRide(rideKey: "r", startedAtEpochMillis: 1, persona: .run, source: RideSource.recorded,
                                   distanceMeters: distance, movingMillis: moving)
        ride.fastest1KMillis = fastest1K
        return ride
    }

    private func award(_ type: AchievementType, previousBest: Double? = nil) -> EarnedAchievement {
        EarnedAchievement(type: type, persona: .run, value: 1, previousBest: previousBest, earnedAtEpochMillis: 1,
                          isCurrentRecord: previousBest != nil)
    }

    /// Stored out of order, as a newer build might write them.
    private var stored: String? {
        AchievementCodec.encode(
            [award(.longestDistance, previousBest: 9_000), award(.fastest1K, previousBest: 300_000),
             award(.first5K), award(.first10K)],
            evaluated: all
        )
    }

    func testAwardsShowInTheOrderProductDecided() {
        let shown = AwardShelf.shown(earnedJson: stored, ride: run(), achievements: true, fastestSplits: true)

        XCTAssertEqual(shown.map(\.type), [.first10K, .first5K, .fastest1K, .longestDistance])
    }

    func testNothingShowsWhileAchievementsIsOff() {
        XCTAssertTrue(AwardShelf.shown(earnedJson: stored, ride: run(), achievements: false, fastestSplits: true).isEmpty)
    }

    func testFastestEffortsHideWhileTheirSwitchIsOffButStayStored() {
        let shown = AwardShelf.shown(earnedJson: stored, ride: run(), achievements: true, fastestSplits: false)

        XCTAssertEqual(shown.map(\.type), [.first10K, .first5K, .longestDistance])
        XCTAssertTrue(AchievementCodec.decode(stored).contains { $0.type == .fastest1K })
    }

    func testATrimThatTakesTheRunUnder10KmTakesThoseClaimsAway() {
        let shown = AwardShelf.shown(earnedJson: stored, ride: run(distance: 8_500), achievements: true, fastestSplits: true)

        XCTAssertEqual(shown.map(\.type), [.first5K, .fastest1K])
    }

    func testTimingIsSkippedWhileFastestSplitsIsOff() {
        let untimed = run(fastest1K: nil)
        // A point every 5 s at 4 m/s: one unbroken 1 km stretch.
        let samples = (0...50).map { EffortSample(timestampMillis: Int64($0) * 5_000, cumulativeDistanceMeters: Double($0) * 20) }

        XCTAssertNil(AwardShelf.timed(untimed, samples: samples, fastestSplits: false).fastest1KMillis)
        XCTAssertNotNil(AwardShelf.timed(untimed, samples: samples, fastestSplits: true).fastest1KMillis)
    }
}
