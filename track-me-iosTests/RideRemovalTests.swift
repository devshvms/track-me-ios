import Foundation
import SwiftData
import XCTest
@testable import track_me_ios

/// TASK-443 (SCOPE_1.9.7 A1): a delete hides the ride at once and purges its points without
/// SwiftData's point-by-point cascade. On-disk SQLite, like the app, so "relaunch" is real.
@MainActor
final class RideRemovalTests: XCTestCase {
    private var storeURL: URL!

    override func setUp() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RideRemovalTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        storeURL = dir.appendingPathComponent("test.store")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent())
    }

    /// A new container on the same file: what the app sees after a relaunch.
    private func launch() throws -> ModelContainer {
        let schema = ModelContainerFactory.schema
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: storeURL))
    }

    /// A saved, finished, non-sample ride of `count` points at 1 Hz.
    @discardableResult
    private func insertRide(points count: Int, title: String, in context: ModelContext) throws -> Ride {
        let start = Date(timeIntervalSince1970: 1_766_000_000)
        let ride = Ride(startTime: start, sourceInfo: "test", title: title)
        ride.endTime = start.addingTimeInterval(TimeInterval(max(count, 60)))
        context.insert(ride)
        try context.save()
        for chunk in stride(from: 0, to: count, by: 1_000) {
            for i in chunk..<min(chunk + 1_000, count) {
                let point = GPSPoint(latitude: 12.9 + Double(i) * 1e-5, longitude: 77.65, altitude: 900,
                                     accuracy: 5, speed: 6, timestamp: start.addingTimeInterval(TimeInterval(i)))
                context.insert(point)
                point.ride = ride
            }
            try context.save()
        }
        return ride
    }

    /// The rides History lists (its predicate, minus the projection).
    private func historyTitles(_ context: ModelContext) throws -> [String] {
        try context.fetch(FetchDescriptor<Ride>(predicate: #Predicate { $0.endTime != nil && !$0.purgePending }))
            .compactMap(\.title).sorted()
    }

    private func counts(_ context: ModelContext) throws -> (rides: Int, points: Int) {
        (try context.fetchCount(FetchDescriptor<Ride>()), try context.fetchCount(FetchDescriptor<GPSPoint>()))
    }

    func testHidingTakesTheRideOutOfHistoryStatsAndSyncAtOnce() throws {
        let container = try launch()
        let context = container.mainContext
        let doomed = try insertRide(points: 300, title: "doomed", in: context)
        try insertRide(points: 200, title: "kept", in: context)

        RideRemoval.hide(doomed)
        try context.save()

        XCTAssertEqual(try historyTitles(context), ["kept"])
        XCTAssertFalse(doomed.qualifiesForStats)
        XCTAssertFalse(FirestoreSyncManager.isRideEligibleForCloudSync(
            isSample: doomed.isSample, pendingDelete: doomed.pendingDelete
        ), "a hidden ride must never be uploaded")
        XCTAssertEqual(try counts(context).points, 500, "the purge, not the hide, removes points")
    }

    func testThePurgeRemovesTheRideAndOnlyItsPoints() throws {
        let container = try launch()
        let context = container.mainContext
        let doomed = try insertRide(points: 300, title: "doomed", in: context)
        try insertRide(points: 200, title: "kept", in: context)
        RideRemoval.hide(doomed)
        try context.save()

        XCTAssertEqual(try RideRemoval.purge(container: container), 1)

        let fresh = ModelContext(container)
        XCTAssertEqual(try counts(fresh).rides, 1)
        XCTAssertEqual(try counts(fresh).points, 200)
        XCTAssertEqual(try historyTitles(fresh), ["kept"])
        XCTAssertEqual(try fresh.fetch(FetchDescriptor<Ride>()).first?.points?.count, 200)
        XCTAssertEqual(try RideRemoval.purge(container: container), 0, "nothing left to purge")
    }

    func testNoCrashWhileAScreenStillHoldsThePurgedRide() throws {
        // Ride Details holds the ride and its loaded points when the rider deletes it.
        let container = try launch()
        let context = container.mainContext
        let held = try insertRide(points: 400, title: "held", in: context)
        try insertRide(points: 100, title: "kept", in: context)
        XCTAssertEqual(held.points?.count, 400)
        let heldTitle = held.title

        RideRemoval.hide(held)
        try context.save()
        try RideRemoval.purge(container: container)

        // The screen's context keeps working: it fetches, saves and lists without the ride.
        XCTAssertEqual(try historyTitles(context), ["kept"])
        XCTAssertEqual(try counts(context).points, 100)
        let kept = try XCTUnwrap(context.fetch(FetchDescriptor<Ride>(predicate: #Predicate { $0.title == "kept" })).first)
        kept.title = "kept, renamed"
        try context.save()
        XCTAssertEqual(heldTitle, "held")
    }

    func testADeleteInterruptedByAKillFinishesOnTheNextLaunch() throws {
        do {
            let container = try launch()
            let doomed = try insertRide(points: 500, title: "doomed", in: container.mainContext)
            try insertRide(points: 50, title: "kept", in: container.mainContext)
            RideRemoval.hide(doomed)
            try container.mainContext.save()
            // Killed here: the purge never ran.
        }
        let relaunched = try launch()
        XCTAssertEqual(try historyTitles(relaunched.mainContext), ["kept"], "still hidden after relaunch")

        XCTAssertEqual(try RideRemoval.purge(container: relaunched), 1)
        XCTAssertEqual(try counts(ModelContext(relaunched)).rides, 1)
        XCTAssertEqual(try counts(ModelContext(relaunched)).points, 50)
    }

    func testAHalfDeletedRideNeverShowsAndIsFinishedNextTime() throws {
        do {
            let container = try launch()
            let doomed = try insertRide(points: 500, title: "doomed", in: container.mainContext)
            try insertRide(points: 50, title: "kept", in: container.mainContext)
            RideRemoval.hide(doomed)
            try container.mainContext.save()
            // Killed between the purge's two saves: points gone, ride row left.
            let id = doomed.id
            let purge = ModelContext(container)
            try purge.delete(model: GPSPoint.self, where: #Predicate { $0.ride?.id == id })
            try purge.save()
        }
        let relaunched = try launch()
        XCTAssertEqual(try historyTitles(relaunched.mainContext), ["kept"])
        XCTAssertEqual(try RideRemoval.purge(container: relaunched), 1)
        XCTAssertEqual(try counts(ModelContext(relaunched)).rides, 1)
    }

    func testAnEightHourRideHidesInstantlyAndPurgesInSeconds() throws {
        let container = try launch()
        let context = container.mainContext
        let doomed = try insertRide(points: 28_801, title: "8 h", in: context)
        try insertRide(points: 1_000, title: "kept", in: context)
        XCTAssertEqual(doomed.points?.count, 28_801)

        var started = Date()
        RideRemoval.hide(doomed)
        try context.save()
        let hide = Date().timeIntervalSince(started)

        started = Date()
        try RideRemoval.purge(container: container)
        let purge = Date().timeIntervalSince(started)

        NSLog("TASK-443: 8 h ride hidden in %.3f s, purged in %.3f s", hide, purge)
        XCTAssertLessThan(hide, 1, "the screen must respond within 1 s (A1)")
        XCTAssertLessThan(purge, 10, "the 1.9.6 cascade took 421 s")
        XCTAssertEqual(try counts(ModelContext(container)).points, 1_000)
        XCTAssertEqual(try historyTitles(ModelContext(container)), ["kept"])
    }
}
