import XCTest
import SwiftData
@testable import track_me_ios

@MainActor
final class RideJoinTests: XCTestCase {
    private func leg(_ seconds: Double) -> Ride {
        let start = Date(timeIntervalSince1970: seconds)
        let ride = Ride(startTime: start)
        ride.endTime = start.addingTimeInterval(120)
        ride.persona = "WALK"
        ride.qualifiesForStats = true
        ride.points = [0.0, 120.0].map {
            GPSPoint(latitude: 12, longitude: 77, altitude: 0, accuracy: 2, speed: 1,
                     timestamp: start.addingTimeInterval($0))
        }
        ride.distanceMeters = 300
        ride.movingDurationMillis = 120_000
        ride.pointCount = 2
        ride.maxSpeedMps = 3
        ride.avgSpeedMps = 2.5
        return ride
    }

    func testInclusiveBoundariesAndInvalidMiddle() throws {
        XCTAssertTrue(JoinedActivity.accepts(gap: 3600, meters: 100))
        XCTAssertFalse(JoinedActivity.accepts(gap: 3601, meters: 100))
        XCTAssertFalse(JoinedActivity.accepts(gap: 3600, meters: 101))
        let a = leg(100)
        let b = leg(3820)
        let c = leg(4000)
        b.source = RideSource.imported
        let join = try XCTUnwrap(JoinedActivity.preview([c, b, a]))
        XCTAssertEqual(join.gaps, [3_600_000, 60_000])
        XCTAssertEqual(join.meters, 900)
        XCTAssertEqual(join.creditedMeters, 600)
        XCTAssertNil(JoinedActivity.preview([a, leg(220)]))
        XCTAssertNil(JoinedActivity.preview([a, leg(219)]))
        b.persona = "RUN"
        XCTAssertNil(JoinedActivity.preview([a, b, c]))
        b.persona = "WALK"
        b.points = []
        XCTAssertNil(JoinedActivity.preview([a, b, c]))
    }

    func testStoreUndoFreesUniqueMembershipAndSurvivesReplay() throws {
        let schema = Schema([Ride.self, GPSPoint.self, RideGroup.self, RideGroupLeg.self])
        let container = try ModelContainer(for: schema, configurations: [
            ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        ])
        let writer = ModelContext(container)
        let a = leg(100)
        let b = leg(300)
        writer.insert(a)
        writer.insert(b)
        try writer.save()
        let ids = Set([a.id, b.id])
        try RideJoins.persist(ids, in: container)
        XCTAssertThrowsError(try RideJoins.persist(ids, in: container))
        let reader = ModelContext(container)
        let originals = try reader.fetch(FetchDescriptor<Ride>())
        XCTAssertTrue(try RideJoins.active(in: reader, rides: originals, enabled: false).isEmpty)
        let group = try XCTUnwrap(RideJoins.active(in: reader, rides: originals, enabled: true).first)
        XCTAssertTrue(try RideJoins.active(in: reader, rides: [a], enabled: true).isEmpty)
        XCTAssertEqual(try RideJoins.retire(group.id, in: container), 2)
        XCTAssertEqual(try RideJoins.retire(group.id, in: container), 0)
        try RideJoins.persist(ids, in: container)
        let final = ModelContext(container)
        XCTAssertEqual(try final.fetchCount(FetchDescriptor<RideGroupLeg>()), 2)
        XCTAssertEqual(try final.fetchCount(FetchDescriptor<Ride>()), 2)
        XCTAssertEqual(try RideJoins.active(in: final, rides: originals, enabled: true).count, 1)
    }

    func testConcurrentMembershipAndWireCompatibility() throws {
        let fields: [String: Any] = [
            "schemaVersion": 1, "persona": "WALK", "isActive": true,
            "createdAtMillis": Int64(100), "updatedAtMillis": Int64(200),
            "sourceRideIds": ["x", "y"], "seamsJson": "[100]", "importedSourceRideIds": ["x"]
        ]
        let first = try XCTUnwrap(RideJoinRecord(id: "a", fields: fields))
        let second = try XCTUnwrap(RideJoinRecord(id: "b", fields: fields))
        XCTAssertEqual(RideJoinRecord.winners([first, second]), ["b"])
        XCTAssertEqual(RideJoinRecord.winners([second, first]), ["b"])
        XCTAssertEqual(RideJoinRecord(id: "a", fields: first.fields), first)
    }
}
