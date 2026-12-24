import Foundation
import SwiftData
import XCTest
@testable import track_me_ios

/// TASK-443: Ride Details sorts a ride's points once per screen, not on every read.
@MainActor
final class RideDetailPointCacheTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        let schema = ModelContainerFactory.schema
        container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))
    }

    override func tearDown() async throws {
        container = nil
    }

    private let start = Date(timeIntervalSince1970: 1_766_000_000)

    private func point(at second: Int, speed: Double) -> GPSPoint {
        GPSPoint(latitude: 12.9 + Double(second) * 1e-5, longitude: 77.65, altitude: 900,
                 accuracy: 5, speed: speed, timestamp: start.addingTimeInterval(TimeInterval(second)))
    }

    /// Points inserted out of order: a parked head and tail around 20 minutes of riding.
    private func insertRide(parkedHeadSeconds: Int, ridingSeconds: Int, parkedTailSeconds: Int) throws -> Ride {
        let ride = Ride(startTime: start, sourceInfo: "test", title: "Cache test")
        context.insert(ride)
        try context.save() // linking points to an unsaved ride is quadratic in SwiftData
        let total = parkedHeadSeconds + ridingSeconds + parkedTailSeconds
        for (index, second) in stride(from: total - 1, through: 0, by: -1).enumerated() {
            let riding = second >= parkedHeadSeconds && second < parkedHeadSeconds + ridingSeconds
            let p = point(at: second, speed: riding ? 6 : 0)
            p.isPaused = !riding
            context.insert(p)
            p.ride = ride
            if index % 1_000 == 999 { try context.save() }
        }
        ride.pointCount = total
        ride.endTime = start.addingTimeInterval(TimeInterval(total))
        try context.save()
        return ride
    }

    func testPointsComeOutInOrderAndTrimmedAsTheTrimmerSays() throws {
        let ride = try insertRide(parkedHeadSeconds: 300, ridingSeconds: 1_200, parkedTailSeconds: 600)
        let cache = RideDetailPointCache()

        let all = cache.all(for: ride)
        XCTAssertEqual(all.count, 2_100)
        XCTAssertEqual(all.map(\.timestamp), all.map(\.timestamp).sorted())

        let expected = RideTrimmer.window(for: all)
        XCTAssertTrue(expected.isTrimmed, "fixture should have a parked head and tail to trim")
        XCTAssertEqual(cache.trim(for: ride), expected)
        let shown = cache.displayed(for: ride, full: false)
        XCTAssertEqual(shown.count, expected.endIndex - expected.startIndex + 1)
        XCTAssertEqual(shown.first?.timestamp, all[expected.startIndex].timestamp)
        XCTAssertEqual(shown.last?.timestamp, all[expected.endIndex].timestamp)
        XCTAssertEqual(cache.displayed(for: ride, full: true).count, all.count)
    }

    func testRepeatedReadsReuseTheSortedPoints() throws {
        let ride = try insertRide(parkedHeadSeconds: 0, ridingSeconds: 600, parkedTailSeconds: 0)
        let cache = RideDetailPointCache()
        XCTAssertEqual(cache.all(for: ride).count, 600)

        // A point added without its stored count changing is not picked up: the cache is not
        // re-sorting on every read.
        let extra = point(at: 600, speed: 6)
        context.insert(extra)
        extra.ride = ride
        XCTAssertEqual(cache.all(for: ride).count, 600)

        // Points change together with `pointCount`, which refreshes the cache.
        ride.pointCount = 601
        XCTAssertEqual(cache.all(for: ride).count, 601)
        XCTAssertEqual(cache.all(for: ride).last?.timestamp, extra.timestamp)
    }

    func testDerivedValuesAreComputedOncePerPointSet() throws {
        let ride = try insertRide(parkedHeadSeconds: 0, ridingSeconds: 300, parkedTailSeconds: 0)
        let cache = RideDetailPointCache()
        var computed = 0
        let make: () -> Int = { computed += 1; return cache.all(for: ride).count }

        XCTAssertEqual(cache.memoized("count", for: ride, make), 300)
        XCTAssertEqual(cache.memoized("count", for: ride, make), 300)
        XCTAssertEqual(computed, 1, "a redraw must reuse the value")
        XCTAssertEqual(cache.memoized("other", for: ride, make), 300)
        XCTAssertEqual(computed, 2, "each key is its own value")

        let extra = point(at: 300, speed: 6)
        context.insert(extra)
        extra.ride = ride
        ride.pointCount = 301
        XCTAssertEqual(cache.memoized("count", for: ride, make), 301, "new points clear derived values")
        XCTAssertEqual(computed, 3)
    }

    func testARideWhosePointsArriveLaterIsStillDrawn() throws {
        let ride = Ride(startTime: start, sourceInfo: "test", title: "Downloaded later")
        context.insert(ride)
        try context.save()
        let cache = RideDetailPointCache()
        XCTAssertTrue(cache.all(for: ride).isEmpty)
        XCTAssertTrue(cache.displayed(for: ride, full: false).isEmpty)

        for second in 0..<120 {
            let p = point(at: second, speed: 6)
            context.insert(p)
            p.ride = ride
        }
        XCTAssertEqual(cache.all(for: ride).count, 120, "an empty result must not be kept")
    }

    func testAnEightHourRideIsSortedOnceAndThenReadForFree() throws {
        let ride = try insertRide(parkedHeadSeconds: 0, ridingSeconds: 28_800, parkedTailSeconds: 0)
        let cache = RideDetailPointCache()
        let firstBegan = Date()
        XCTAssertEqual(cache.all(for: ride).count, 28_800)
        let first = Date().timeIntervalSince(firstBegan)

        let began = Date()
        for _ in 0..<20 {
            _ = cache.displayed(for: ride, full: false)
            _ = cache.trim(for: ride)
            _ = cache.all(for: ride)
        }
        let repeated = Date().timeIntervalSince(began)
        print("TASK-443: 8 h ride sorted in \(String(format: "%.3f", first)) s, 60 more reads in \(String(format: "%.3f", repeated)) s")
        // The first read loads every point from the store (a Debug build here); it is the
        // repeats that used to sort the ride ~40 times per redraw.
        XCTAssertLessThan(first, 10)
        XCTAssertLessThan(repeated, 0.2)
    }
}
