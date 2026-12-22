import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `AchievementRecorderTest`.
@MainActor
final class AchievementRecorderTests: XCTestCase {

    private final class FakeStore: AchievementStore {
        var facts: [AchievementRide]
        var json: [String: String] = [:]
        var timed: [String] = []
        var writes: [String] = []

        init(_ facts: [AchievementRide]) { self.facts = facts }

        func runsAndWalks() -> [AchievementRecorder.StoredRide] {
            facts.map { AchievementRecorder.StoredRide(facts: $0, earnedJson: json[$0.rideKey]) }
        }

        func effortSamples(rideKey: String) -> [EffortSample] {
            timed.append(rideKey)
            return []
        }

        func saveEarned(rideKey: String, json: String?) {
            writes.append(rideKey)
            self.json[rideKey] = json
        }
    }

    private func run(_ key: String, _ meters: Double, _ moving: Int64, isSample: Bool = false) -> AchievementRide {
        var ride = AchievementRide(rideKey: key, startedAtEpochMillis: Int64(key)! * 1_000, persona: .run,
                                   source: RideSource.recorded, distanceMeters: meters, movingMillis: moving)
        ride.isSample = isSample
        return ride
    }

    func testALongerRunEarnsLongestDistanceTheFirstStaysABaselineAndARepeatWritesNothing() throws {
        let store = FakeStore([run("1", 3_000, 1_200_000), run("2", 3_500, 1_100_000)])
        let recorder = AchievementRecorder(store: store)

        let first = recorder.refresh(fastestSplits: false)!
        XCTAssertEqual(first.written, ["2"])
        XCTAssertEqual(first.newlyEarned, ["2": [.longestDistance]])
        let award = try XCTUnwrap(AchievementCodec.decode(store.json["2"]).first)
        XCTAssertEqual(award.previousBest, 3_000)
        XCTAssertTrue(award.isCurrentRecord)

        let again = recorder.refresh(fastestSplits: false)!
        XCTAssertTrue(again.written.isEmpty)
        XCTAssertEqual(store.writes, ["2"])
    }

    func testBeatingARecordRewritesTheOlderRidesMarkerButGivesItNothingNew() throws {
        let store = FakeStore([run("1", 3_000, 1_200_000), run("2", 3_500, 1_100_000)])
        let recorder = AchievementRecorder(store: store)
        _ = recorder.refresh(fastestSplits: false)

        store.facts.append(run("3", 4_000, 1_000_000))
        let outcome = recorder.refresh(fastestSplits: false)!

        XCTAssertEqual(outcome.written, ["2", "3"])
        XCTAssertEqual(outcome.newlyEarned, ["3": [.longestDistance]])
        XCTAssertEqual(AchievementCodec.decode(store.json["2"]).first?.isCurrentRecord, false)
    }

    func testWithFastestSplitsOffNoPointsAreReadAndAStoredFastestAwardSurvives() {
        let store = FakeStore([run("1", 3_000, 1_200_000), run("2", 3_500, 1_100_000)])
        let fastest = EarnedAchievement(type: .fastest1K, persona: .run, value: 290_000, previousBest: 300_000,
                                        earnedAtEpochMillis: 2_000, isCurrentRecord: true)
        store.json["2"] = AchievementCodec.encode([fastest], evaluated: AchievementType.evaluated(fastestSplits: true))

        let outcome = AchievementRecorder(store: store).refresh(fastestSplits: false)!

        XCTAssertTrue(store.timed.isEmpty)
        XCTAssertEqual(outcome.newlyEarned, ["2": [.longestDistance]])
        XCTAssertEqual(AchievementCodec.decode(store.json["2"]).map(\.type), [.fastest1K, .longestDistance])
    }

    func testOnlyEligibleRidesAreTimed() {
        let store = FakeStore([run("1", 3_000, 1_200_000), run("2", 3_500, 1_100_000, isSample: true)])

        _ = AchievementRecorder(store: store).refresh(fastestSplits: true)

        XCTAssertEqual(store.timed, ["1"])
    }
}
