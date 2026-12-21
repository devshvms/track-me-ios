import XCTest
import SwiftData
@testable import track_me_ios

/// TASK-422 Slice 2b: what the SwiftData store hands the recorder and the Wait gate. The twin of
/// Android's `RoomAchievementStoreTest` "a ride still recording is not replayed".
@MainActor
final class SwiftDataAchievementStoreTests: XCTestCase {

    private func ride(_ persona: RidePersona, finished: Bool, firestoreId: String? = nil) -> Ride {
        let ride = Ride(startTime: Date(timeIntervalSince1970: 1_000))
        ride.persona = persona.rawValue
        ride.endTime = finished ? Date(timeIntervalSince1970: 2_000) : nil
        ride.firestoreId = firestoreId
        return ride
    }

    func testARideStillRecordingIsNotReplayedAndOnlyCloudLinkedRidesCount() throws {
        let container = try ModelContainer(
            for: Ride.self, GPSPoint.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        let finishedRun = ride(.run, finished: true, firestoreId: "cloud-1")
        let recordingRun = ride(.run, finished: false)
        let finishedWalk = ride(.walk, finished: true)
        let finishedBike = ride(.cycling, finished: true, firestoreId: "cloud-2")
        [finishedRun, recordingRun, finishedWalk, finishedBike].forEach(context.insert)
        try context.save()

        let keys = Set(SwiftDataAchievementStore(context: context).runsAndWalks().map(\.rideKey))
        XCTAssertEqual(keys, [finishedRun.id.uuidString, finishedWalk.id.uuidString])

        // Every cloud-linked ride counts toward the gate, whatever its persona.
        XCTAssertEqual(SwiftDataAchievementStore.cloudLinkedRideCount(context: context), 2)
    }
}
