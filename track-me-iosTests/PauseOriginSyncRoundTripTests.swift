import XCTest
import SwiftData
@testable import track_me_ios

@MainActor
final class PauseOriginSyncRoundTripTests: XCTestCase {

    func testPointPayloadOmitsNilAndWritesOnlyAutoOrManual() {
        let ts = Date(timeIntervalSince1970: 1_700_000_000)

        let autoPoint = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: ts, isPaused: true, pauseOrigin: "AUTO")
        XCTAssertEqual(FirestoreSyncManager.pointPayload(autoPoint)["pauseOrigin"] as? String, "AUTO")

        let manualPoint = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: ts, isPaused: true, pauseOrigin: "MANUAL")
        XCTAssertEqual(FirestoreSyncManager.pointPayload(manualPoint)["pauseOrigin"] as? String, "MANUAL")

        let unknownPoint = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: ts, isPaused: true, pauseOrigin: nil)
        XCTAssertNil(FirestoreSyncManager.pointPayload(unknownPoint)["pauseOrigin"])

        let unrecognizedPoint = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: ts, isPaused: true, pauseOrigin: "BOGUS")
        XCTAssertNil(unrecognizedPoint.pauseOrigin)
        XCTAssertNil(FirestoreSyncManager.pointPayload(unrecognizedPoint)["pauseOrigin"])
    }

    func testParseFirestorePointsRoundTripsAndroidPauseOriginValues() {
        let raw: [[String: Any]] = [
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_000_000, "isPaused": true, "pauseOrigin": "AUTO"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_001_000, "isPaused": true, "pauseOrigin": "MANUAL"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_002_000, "isPaused": true],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_003_000, "isPaused": true, "pauseOrigin": "UNKNOWN"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_004_000, "isPaused": true, "pauseOrigin": " AUTO "],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_005_000, "isPaused": true, "pauseOrigin": "MANUAL\n"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_006_000, "isPaused": true, "pauseOrigin": "auto"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_007_000, "isPaused": true, "pauseOrigin": "manual"],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_008_000, "isPaused": true, "pauseOrigin": 123],
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_009_000, "isPaused": true, "pauseOrigin": true]
        ]
        let decoded = parseFirestorePoints(raw)
        XCTAssertEqual(decoded.count, 10)
        XCTAssertEqual(decoded[0].pauseOrigin, "AUTO")
        XCTAssertEqual(decoded[1].pauseOrigin, "MANUAL")
        for index in 2..<decoded.count {
            XCTAssertNil(decoded[index].pauseOrigin, "Expected nil pauseOrigin for index \(index)")
        }
    }

    func testPauseOriginNormalizeAndHelpersMatchAndroidContract() {
        XCTAssertEqual(PauseOriginWire.normalize("AUTO"), "AUTO")
        XCTAssertEqual(PauseOriginWire.normalize("MANUAL"), "MANUAL")

        let malformed: [String?] = [nil, "", " ", " AUTO ", "MANUAL\n", "auto", "manual", "UNKNOWN", "BOGUS"]
        for raw in malformed {
            XCTAssertNil(PauseOriginWire.normalize(raw), "Expected nil for \(String(describing: raw))")
            let pt = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: Date(timeIntervalSince1970: 1_700_000_000), isPaused: true, pauseOrigin: raw)
            XCTAssertNil(pt.pauseOrigin)
            XCTAssertNil(FirestoreSyncManager.pointPayload(pt)["pauseOrigin"])
            XCTAssertFalse(pt.isConfirmedAutoPause)
            XCTAssertTrue(pt.isUnknownPauseOrigin)
            XCTAssertFalse(pt.isManualPauseBoundary)
        }

        // Post-init mutated malformed value still classifies as UNKNOWN and omits wire field.
        let mutated = GPSPoint(latitude: 12.9, longitude: 77.6, altitude: 900, accuracy: 4, speed: 0, timestamp: Date(timeIntervalSince1970: 1_700_000_000), isPaused: true, pauseOrigin: "AUTO")
        mutated.pauseOrigin = " AUTO "
        XCTAssertFalse(mutated.isConfirmedAutoPause)
        XCTAssertTrue(mutated.isUnknownPauseOrigin)
        XCTAssertFalse(mutated.isManualPauseBoundary)
        XCTAssertNil(FirestoreSyncManager.pointPayload(mutated)["pauseOrigin"])
    }

    func testSavePointBackgroundPersistsManualAutoNilAndRejectsMalformedPauseOrigins() async throws {
        let schema = Schema([Ride.self, GPSPoint.self, HomeDashboardIndex.self, RideGroup.self, RideGroupLeg.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [config])

        let previousContainer = DataRepository.shared.container
        DataRepository.shared.container = container
        defer { DataRepository.shared.container = previousContainer }

        let rideId = UUID()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let ride = Ride(id: rideId, startTime: base, sourceInfo: "Test", isSynced: false, title: "Test Ride")
        XCTAssertTrue(DataRepository.shared.saveRide(ride))

        DataRepository.shared.savePointBackground(rideId: rideId, lat: 12.9, lng: 77.6, alt: 900, acc: 4, spd: 0, ts: base, paused: true, pauseOrigin: PauseOriginWire.manual)
        DataRepository.shared.savePointBackground(rideId: rideId, lat: 12.9, lng: 77.6, alt: 900, acc: 4, spd: 0, ts: base.addingTimeInterval(1), paused: true, pauseOrigin: PauseOriginWire.auto)
        DataRepository.shared.savePointBackground(rideId: rideId, lat: 12.9, lng: 77.6, alt: 900, acc: 4, spd: 3, ts: base.addingTimeInterval(2), paused: false, pauseOrigin: PauseOriginWire.auto)
        DataRepository.shared.savePointBackground(rideId: rideId, lat: 12.9, lng: 77.6, alt: 900, acc: 4, spd: 0, ts: base.addingTimeInterval(3), paused: true, pauseOrigin: " AUTO ")
        await DataRepository.shared.flushPendingPointWrites()

        let verifyContext = ModelContext(container)
        let saved = try verifyContext.fetch(FetchDescriptor<GPSPoint>(sortBy: [SortDescriptor(\.timestamp)]))
        XCTAssertEqual(saved.count, 4)

        XCTAssertEqual(saved[0].pauseOrigin, "MANUAL")
        XCTAssertTrue(saved[0].isManualPauseBoundary)
        XCTAssertFalse(saved[0].isConfirmedAutoPause)

        XCTAssertEqual(saved[1].pauseOrigin, "AUTO")
        XCTAssertTrue(saved[1].isConfirmedAutoPause)
        XCTAssertFalse(saved[1].isUnknownPauseOrigin)

        XCTAssertNil(saved[2].pauseOrigin)
        XCTAssertFalse(saved[2].isPaused)

        XCTAssertNil(saved[3].pauseOrigin)
        XCTAssertTrue(saved[3].isUnknownPauseOrigin)
        XCTAssertFalse(saved[3].isConfirmedAutoPause)
    }

    func testEarnedAchievementsJsonDecodesOnDownloadedRide() {
        let ride = FirestoreSyncManager.parseRideDocument(
            docId: "ride-1",
            data: [
                "startTime": 1_700_000_000_000,
                "endTime": 1_700_003_600_000,
                "persona": "RUN",
                "earnedAchievementsJson": "{\"schemaVersion\":1,\"awards\":[]}"
            ],
            points: [],
            chunkCount: 0
        )
        XCTAssertEqual(ride?.earnedAchievementsJson, "{\"schemaVersion\":1,\"awards\":[]}")
    }
}
