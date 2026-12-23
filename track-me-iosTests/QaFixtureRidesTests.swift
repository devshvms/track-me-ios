import Foundation
import SwiftData
import XCTest
@testable import track_me_ios

/// TASK-441 / SCOPE_1.9.6 §4: the synthetic 1 h and 8 h performance rides (debug builds only).
/// The twin of Android's `QaFixtureRidesTest`.
@MainActor
final class QaFixtureRidesTests: XCTestCase {

    func testTheRidesAre1HzTracesOfOneAndEightHours() {
        for (length, count) in [(QaFixtureRides.Length.oneHour, 3_601), (.eightHours, 28_801)] {
            let trace = QaFixtureRides.trace(length)
            XCTAssertEqual(trace.samples.count, count)
            XCTAssertTrue(zip(trace.samples, trace.samples.dropFirst()).allSatisfy { $1.offset - $0.offset == 1 })
            XCTAssertEqual(trace.durationSeconds, length.hours * 3_600)
        }
    }

    func testTheSameLengthAlwaysGivesTheSameTrace() {
        XCTAssertEqual(QaFixtureRides.trace(.oneHour), QaFixtureRides.trace(.oneHour))
    }

    func testTheTraceCarriesTheLoadTheChartAndMapAreMeasuredOn() {
        let trace = QaFixtureRides.trace(.eightHours)
        // An auto-pause every 20 minutes: 23 two-minute stops in 8 h, each one a chart strip.
        let paused = trace.samples.filter(\.isPaused)
        XCTAssertEqual(paused.count, 23 * 120)
        XCTAssertTrue(paused.allSatisfy { $0.speed == 0 })
        XCTAssertEqual(trace.pausedSeconds, paused.count)
        let average = trace.distanceMeters / Double(trace.movingSeconds)
        XCTAssertTrue((5.0...8.0).contains(average), "realistic cycling speed, got \(average)")
        let altitudes = trace.samples.map(\.altitude)
        XCTAssertGreaterThan(altitudes.max()! - altitudes.min()!, 50)
        XCTAssertFalse(trace.samples.first!.isPaused)
        XCTAssertFalse(trace.samples.last!.isPaused, "the ride finishes moving")
    }

    func testAFixtureIsALocalSampleThatNeverEarnsOrSyncs() async throws {
        let container = try ModelContainer(
            for: Ride.self, GPSPoint.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        try await QaFixtureRides.insertRide(.oneHour, startTime: Date(timeIntervalSince1970: 1_766_000_000), into: context)
        try context.save()

        let ride = try XCTUnwrap(context.fetch(FetchDescriptor<Ride>()).first)
        XCTAssertEqual(ride.source, RideSource.qaFixture)
        XCTAssertTrue(ride.isSample, "samples are never synced")
        XCTAssertFalse(RideSource.earnsProgress(ride.source))
        XCTAssertFalse(ride.qualifiesForStats, "out of stats and the dashboard")
        XCTAssertFalse(FirestoreSyncManager.isRideEligibleForCloudSync(
            isSample: ride.isSample, pendingDelete: ride.pendingDelete
        ))
        XCTAssertEqual(ride.points?.count, 3_601)
        XCTAssertEqual(ride.points?.filter(\.isConfirmedAutoPause).count, 2 * 120)
        XCTAssertNotNil(ride.routePolyline, "dashboard metadata built from the fresh points")
    }

    func testImportAndDeleteLeaveTheOnboardingSampleAlone() async throws {
        let container = try ModelContainer(
            for: Ride.self, GPSPoint.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let defaults = UserDefaults(suiteName: "QaFixtureRidesTests.\(UUID().uuidString)")!

        // The 1 h ride only: importing the 8 h one takes the better part of a minute on the Simulator.
        try await QaFixtureImporter.importFixtures(QaFixtureImporter.lengths(for: "1h"), context: context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Ride>()), 1)

        // The fixtures are samples, but the onboarding sample still seeds: they don't stand in for it.
        OnboardingSampleRideSeeder.initialize(defaults: defaults, onboardingState: .pending, wasUpdated: false)
        OnboardingSampleRideSeeder.request(defaults: defaults)
        XCTAssertTrue(try OnboardingSampleRideSeeder.seedIfNeeded(
            context: context, defaults: defaults, onboardingState: .done, title: "Sample ride"
        ))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Ride>()), 2)

        XCTAssertEqual(try QaFixtureImporter.delete(context: context), 1)
        let left = try context.fetch(FetchDescriptor<Ride>())
        XCTAssertEqual(left.map(\.source), [RideSource.recorded], "only the onboarding sample remains")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<GPSPoint>()), left.first?.points?.count,
                       "the fixtures' points went with them")
        XCTAssertEqual(QaFixtureImporter.lengths(for: "8h"), [.eightHours])
        XCTAssertEqual(QaFixtureImporter.lengths(for: "all"), [.oneHour, .eightHours])
    }
}
