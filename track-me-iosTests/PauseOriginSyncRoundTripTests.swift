import XCTest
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
            ["lat": 12.9, "lng": 77.6, "altitude": 900.0, "accuracy": 4.0, "speed": 0.0, "timestamp": 1_700_000_003_000, "isPaused": true, "pauseOrigin": "UNKNOWN"]
        ]
        let decoded = parseFirestorePoints(raw)
        XCTAssertEqual(decoded.count, 4)
        XCTAssertEqual(decoded[0].pauseOrigin, "AUTO")
        XCTAssertEqual(decoded[1].pauseOrigin, "MANUAL")
        XCTAssertNil(decoded[2].pauseOrigin)
        XCTAssertNil(decoded[3].pauseOrigin)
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
