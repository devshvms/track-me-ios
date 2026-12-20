import CoreLocation
import XCTest
@testable import track_me_ios

@MainActor
final class RunWalkRouteOverlayTests: XCTestCase {

    private func straightWalk(lengthMeters: Int, stepMeters: Double = 10.0) -> [RouteOverlaySample] {
        let count = Int(Double(lengthMeters) / stepMeters) + 1
        let dLat = stepMeters / 111_195.0
        let baseTs: Int64 = 1_700_000_000_000
        return (0..<count).map { i in
            RouteOverlaySample(
                rawIndex: i,
                latitude: 12.9000 + Double(i) * dLat,
                longitude: 77.6000,
                timestampMillis: baseTs + Int64(i) * 5_000,
                isPaused: false,
                cumulativeDistanceMeters: Double(i) * stepMeters
            )
        }
    }

    func testEligibilityRestrictsKmMarkersToRunAndWalkOnly() {
        XCTAssertTrue(RunWalkRouteOverlay.isEligible(.run))
        XCTAssertTrue(RunWalkRouteOverlay.isEligible(.walk))
        XCTAssertFalse(RunWalkRouteOverlay.isEligible(.cycling))
        XCTAssertFalse(RunWalkRouteOverlay.isEligible(.bikeDrive))
        XCTAssertFalse(RunWalkRouteOverlay.isEligible(.carDrive))
        XCTAssertFalse(RunWalkRouteOverlay.isEligible(.auto))

        XCTAssertLessThan(
            RunWalkRouteOverlay.strokeWidthPt(persona: .run, isZoomedIn: false),
            RunWalkRouteOverlay.strokeWidthPt(persona: .carDrive, isZoomedIn: false)
        )
    }

    func testStraightWalkEmitsCompletedKmAndMileMarkersWithoutAlteringDistance() {
        let walk = straightWalk(lengthMeters: 3_400, stepMeters: 10.0)
        let kmMarkers = RunWalkRouteOverlay.buildDistanceMarkers(samples: walk, imperial: false)
        XCTAssertEqual(kmMarkers.map(\.unitNumber), [1, 2, 3])
        XCTAssertEqual(kmMarkers.map(\.rawIndex), [100, 200, 300])

        let mileMarkers = RunWalkRouteOverlay.buildDistanceMarkers(samples: walk, imperial: true)
        XCTAssertEqual(mileMarkers.map(\.unitNumber), [1, 2])

        let rawCoords = walk.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        let dejittered = RunWalkRouteOverlay.dejitterDisplayCoordinates(rawCoords)
        XCTAssertEqual(rawCoords.first, dejittered.first)
        XCTAssertEqual(rawCoords.last, dejittered.last)
        XCTAssertEqual(RunWalkRouteOverlay.canonicalCumulativeDistances(walk).last ?? 0, 3_400.0, accuracy: 0.001)
    }

    func testRepeatedLapCollidingMarkersGroupIntoPassPickerPair() {
        let base: Int64 = 1_700_000_000_000
        let markers = [
            RouteDistanceMarker(unitNumber: 2, rawIndex: 200, latitude: 12.9000, longitude: 77.6000, timestampMillis: base + 600_000, bearingDegrees: 90),
            RouteDistanceMarker(unitNumber: 5, rawIndex: 500, latitude: 12.9001, longitude: 77.6001, timestampMillis: base + 1_500_000, bearingDegrees: 270),
            RouteDistanceMarker(unitNumber: 3, rawIndex: 300, latitude: 12.9050, longitude: 77.6050, timestampMillis: base + 900_000, bearingDegrees: 180)
        ]
        let clusters = RunWalkRouteOverlay.clusterMarkers(markers, overviewScale: false, clusterRadiusMeters: 40.0)
        XCTAssertEqual(clusters.count, 2)

        let colliding = clusters.first { $0.isMultiPass }
        XCTAssertEqual(colliding?.label, "2 · 5")
        XCTAssertEqual(colliding?.markers.map(\.unitNumber), [2, 5])
        XCTAssertEqual(clusters.first { !$0.isMultiPass }?.label, "3")
    }

    func testDejitterClampsDisplacementAndPathMatchingStubStaysOff() {
        let raw = [
            CLLocationCoordinate2D(latitude: 12.9000, longitude: 77.6000),
            CLLocationCoordinate2D(latitude: 12.90005, longitude: 77.60008),
            CLLocationCoordinate2D(latitude: 12.9001, longitude: 77.6000)
        ]
        let smoothed = RunWalkRouteOverlay.dejitterDisplayCoordinates(raw)
        let shift = RunWalkRouteOverlay.haversineMeters(raw[1].latitude, raw[1].longitude, smoothed[1].latitude, smoothed[1].longitude)
        XCTAssertLessThanOrEqual(shift, 3.51)

        let matched = RunWalkRouteOverlay.resolveDisplayPath(recordedCoordinates: raw, persona: .run, isPathMatchingEnabled: true)
        XCTAssertEqual(matched, raw)
    }

    func testLegacyRideWithoutCheckpointsScalesToOfficialDistance() {
        let legacyWalk = straightWalk(lengthMeters: 5_090, stepMeters: 10.0).map {
            RouteOverlaySample(
                rawIndex: $0.rawIndex,
                latitude: $0.latitude,
                longitude: $0.longitude,
                timestampMillis: $0.timestampMillis,
                isPaused: $0.isPaused,
                cumulativeDistanceMeters: nil
            )
        }
        let markers = RunWalkRouteOverlay.buildDistanceMarkers(
            samples: legacyWalk,
            imperial: false,
            authoritativeTotalDistanceMeters: 4_800.0
        )
        XCTAssertEqual(markers.map(\.unitNumber), [1, 2, 3, 4])
    }
}
