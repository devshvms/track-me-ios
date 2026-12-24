import XCTest
@testable import track_me_ios

/// TASK-422 Slice 2b / SCOPE_1.9.6 §4: "Wait" for the whole history, then recompute silently. The
/// twin of Android's `AchievementSyncTest`.
@MainActor
final class AchievementSyncTests: XCTestCase {

    private final class FakeStore: AchievementStore {
        var facts: [AchievementRide]
        var json: [String: String] = [:]
        var writes: [String] = []

        init(_ facts: [AchievementRide]) { self.facts = facts }

        func runsAndWalks() -> [AchievementRecorder.StoredRide] {
            facts.map { AchievementRecorder.StoredRide(facts: $0, earnedJson: json[$0.rideKey]) }
        }

        func effortSamples(rideKey: String) -> [EffortSample] { [] }

        func saveEarned(rideKey: String, json: String?) {
            writes.append(rideKey)
            self.json[rideKey] = json
        }
    }

    private final class Harness {
        let store: FakeStore
        var complete: Bool
        var achievements: Bool
        var reported: [AchievementType] = []
        let gate = AchievementFinalizingGate()

        init(_ rides: [AchievementRide], complete: Bool, achievements: Bool = true) {
            store = FakeStore(rides)
            self.complete = complete
            self.achievements = achievements
        }

        var sync: AchievementSync {
            AchievementSync(
                recorder: AchievementRecorder(store: store),
                achievementsOn: { self.achievements },
                fastestSplitsOn: { false },
                historyComplete: { self.complete },
                earned: { self.reported.append($0) },
                finalizing: gate
            )
        }
    }

    private func run(_ key: String, _ meters: Double) -> AchievementRide {
        AchievementRide(rideKey: key, startedAtEpochMillis: Int64(key)! * 1_000, persona: .run,
                        source: RideSource.recorded, distanceMeters: meters, movingMillis: 1_000_000)
    }

    func testTheHistoryIsCompleteOnlyWhenThatIsKnown() {
        // Signed out: complete only when nothing here came from a cloud account.
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: false, serverCloudRideCount: nil, localCloudRideCount: 0))
        XCTAssertFalse(HistoryCompleteness.isComplete(signedIn: false, serverCloudRideCount: nil, localCloudRideCount: 3))
        // Signed in with no server count this session: unknown, so wait.
        XCTAssertFalse(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: nil, localCloudRideCount: 0))
        XCTAssertFalse(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: nil, localCloudRideCount: 40))
        // A server count: no cloud rides, or every one of them is here.
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: 0, localCloudRideCount: 0))
        XCTAssertFalse(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: 40, localCloudRideCount: 39))
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: 40, localCloudRideCount: 40))
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: 40, localCloudRideCount: 41))
        // Paging reached the end: nothing left to fetch, whatever the count says.
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: nil, localCloudRideCount: 5, cloudPagingReachedEnd: true))
        XCTAssertTrue(HistoryCompleteness.isComplete(signedIn: true, serverCloudRideCount: 40, localCloudRideCount: 39, cloudPagingReachedEnd: true))
    }

    func testWhileTheHistoryIsIncompleteASaveAwardsNothingAndCompletingItRecomputesSilently() throws {
        let h = Harness([run("1", 3_000), run("2", 3_500)], complete: false)

        XCTAssertNil(h.sync.rideSaved(rideKey: "2"))
        XCTAssertNil(h.sync.reconcile())
        XCTAssertTrue(h.store.writes.isEmpty)

        h.complete = true
        let outcome = try XCTUnwrap(h.sync.reconcile())
        XCTAssertEqual(outcome.newlyEarned, ["2": [.longestDistance]])
        XCTAssertTrue(h.reported.isEmpty, "a recompute never reports achievement_earned")
    }

    func testASaveWithTheHistoryCompleteReportsOnlyThatRidesNewAwards() throws {
        let h = Harness([run("1", 3_000), run("2", 3_500)], complete: true)
        h.sync.reconcile()

        // Ride 3 takes the record from ride 2: ride 2's row is rewritten, but only ride 3 reports.
        h.store.facts.append(run("3", 4_000))
        let outcome = try XCTUnwrap(h.sync.rideSaved(rideKey: "3"))
        XCTAssertEqual(Set(outcome.written), ["2", "3"])
        XCTAssertEqual(h.reported, [.longestDistance])

        // Saving a ride that earns nothing reports nothing, even though the replay ran.
        h.store.facts.append(run("4", 1_000))
        h.sync.rideSaved(rideKey: "4")
        XCTAssertEqual(h.reported, [.longestDistance])
    }

    func testWithAchievementsOffNothingIsWrittenOrReported() throws {
        let h = Harness([run("1", 3_000), run("2", 3_500)], complete: true, achievements: false)

        XCTAssertNil(h.sync.rideSaved(rideKey: "2"))
        XCTAssertNil(h.sync.reconcile())
        XCTAssertTrue(h.store.writes.isEmpty)
        XCTAssertTrue(h.reported.isEmpty)

        // Turning the switch on later backfills silently.
        h.achievements = true
        XCTAssertEqual(try XCTUnwrap(h.sync.reconcile()).written, ["2"])
        XCTAssertTrue(h.reported.isEmpty)
    }

    // MARK: TASK-440: a flag, sign-in or cloud-count change while a ride is being finalized.

    func testAReconcileDuringFinalizationStandsAsideSoTheSavedRideStillReportsItsAward() throws {
        let h = Harness([run("1", 3_000), run("2", 3_500)], complete: true)
        h.sync.reconcile()
        h.store.writes.removeAll()

        h.gate.begin("3")
        // The save wrote the end time: ride 3 is now a finished Run in the store.
        h.store.facts.append(run("3", 4_000))
        // A switch flips before rideSaved. Before TASK-440 this stored ride 3's award silently.
        XCTAssertNil(h.sync.reconcile())
        XCTAssertTrue(h.store.writes.isEmpty, "nothing written while ride 3 is finalizing")

        let outcome = try XCTUnwrap(h.sync.rideSaved(rideKey: "3"))
        XCTAssertEqual(outcome.newlyEarned["3"], [.longestDistance])
        XCTAssertEqual(h.reported, [.longestDistance])
        XCTAssertTrue(h.gate.end("3"), "the skipped reconcile is owed a run")
    }

    func testASkippedReconcileIsOwedOnlyOnceTheLastFinalizingRideIsDone() throws {
        let h = Harness([run("1", 3_000), run("2", 3_500)], complete: false)
        h.gate.begin("3")
        h.gate.begin("4")
        h.store.facts.append(run("3", 4_000))
        XCTAssertNil(h.sync.rideSaved(rideKey: "3"))

        // The history completes (a sign-in) mid-finalize: the reconcile stands aside.
        h.complete = true
        XCTAssertNil(h.sync.reconcile())
        XCTAssertFalse(h.gate.end("3"), "ride 4 is still finalizing")
        XCTAssertTrue(h.gate.end("4"))
        XCTAssertFalse(h.gate.end("4"), "owed once, not twice")

        // The host's deferred reconcile catches up silently.
        let outcome = try XCTUnwrap(h.sync.reconcile())
        XCTAssertTrue(outcome.written.contains("3"))
        XCTAssertTrue(h.reported.isEmpty, "a recompute never reports achievement_earned")
    }

    func testFinalizingWithNoReconcileInBetweenOwesNothing() {
        let h = Harness([run("1", 3_000)], complete: true)
        h.gate.begin("2")
        XCTAssertFalse(h.gate.end("2"))
        XCTAssertNotNil(h.sync.reconcile())
    }

    func testARefreshToldToSkipAfterReadingTheHistoryWritesNothing() {
        let store = FakeStore([run("1", 3_000), run("2", 3_500)])
        var asked = 0

        let outcome = AchievementRecorder(store: store).refresh(fastestSplits: false, skipIf: { asked += 1; return true })

        XCTAssertNil(outcome)
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(store.writes.isEmpty)
    }
}
