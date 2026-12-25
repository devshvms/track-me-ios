import CoreLocation
import UIKit
import XCTest
@testable import track_me_ios

@MainActor
final class RecapLivePreviewModelTests: XCTestCase {
    private let metersPerDegree = 111_320.0
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func drive(meters: Double, latitude: Double) -> [GPSPoint] {
        stride(from: 0.0, through: meters, by: 50).enumerated().map { i, east in
            GPSPoint(latitude: latitude, longitude: 77.5 + east / metersPerDegree, altitude: 0, accuracy: 5,
                     speed: 10, timestamp: start.addingTimeInterval(Double(i) * 5), isPaused: false)
        }
    }

    private func selection() -> (RecapSelection, [UUID: [GPSPoint]]) {
        let trips = [
            RecapTripCandidate(id: UUID(), startedAt: start, distanceMeters: 20_000, persona: .cycling),
            RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(86_400), distanceMeters: 30_000, persona: .carDrive),
        ]
        let window = RecapWindow(period: .week, key: "2026-W48", start: start, end: start.addingTimeInterval(7 * 86_400))
        let selection = RecapSelection(window: window,
                                       trips: trips.enumerated().map { RecapSelection.Trip(candidate: $1, importanceRank: $0) },
                                       totalTrips: 2, totalMeters: 50_000, omittedTrips: 0,
                                       personaCounts: [.cycling: 1, .carDrive: 1], isEligible: true)
        let points = Dictionary(uniqueKeysWithValues: trips.enumerated().map { ($1.id, drive(meters: $1.distanceMeters, latitude: 12.9 + Double($0))) })
        return (selection, points)
    }

    private final class Counter { var shots = 0 }

    private func model(_ counter: Counter) -> RecapLivePreviewModel {
        RecapLivePreviewModel(snapshot: { _, routes, _ in
            counter.shots += 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
            return (image, routes.mapValues { $0.map { CGPoint(x: $0.longitude, y: $0.latitude) } })
        })
    }

    private func prepare(_ model: RecapLivePreviewModel, _ selection: RecapSelection, _ points: [UUID: [GPSPoint]]) async {
        await model.prepare(selection, points: { points[$0] ?? [] },
                            place: { _ in RecapPlace(city: "City", countryCode: "IN", countryName: "India") }, localeCode: "en")
    }

    func testThePlayheadLoopsOverTheRecap() {
        XCTAssertEqual(RecapLivePreviewModel.playhead(elapsed: 0, duration: 50), 0)
        XCTAssertEqual(RecapLivePreviewModel.playhead(elapsed: 51, duration: 50), 1, accuracy: 1e-9)
        XCTAssertEqual(RecapLivePreviewModel.playhead(elapsed: -1, duration: 50), 49, accuracy: 1e-9)
        XCTAssertEqual(RecapLivePreviewModel.playhead(elapsed: 10, duration: 0), 0)
        XCTAssertEqual(RecapLivePreviewModel.playhead(elapsed: .nan, duration: 50), 0)
    }

    func testItPlaysTheTickedTripsOnMapsAndSwitchesDoNotSnapshotAgain() async throws {
        let counter = Counter()
        let preview = model(counter)
        let (selection, points) = selection()
        let all = Set(selection.trips.map(\.candidate.id))
        await prepare(preview, selection, points)
        XCTAssertFalse(preview.isPreparing)

        await preview.update(selection, included: all, options: RecapComposerOptions(), unit: .metric, localeCode: "en")
        XCTAssertNotNil(preview.composer)
        XCTAssertTrue(preview.hasMapFrames)
        XCTAssertGreaterThan(preview.durationSeconds, RecapTimeline.introSeconds)
        let shots = counter.shots
        XCTAssertGreaterThan(shots, 0)

        let before = try XCTUnwrap(preview.composer)
        await preview.update(selection, included: all, options: RecapComposerOptions(showPlaceNames: false, showCountryLabel: true),
                             unit: .metric, localeCode: "en")
        XCTAssertFalse(preview.composer === before, "a new composer with the new switches")
        XCTAssertTrue(preview.hasMapFrames)
        XCTAssertEqual(counter.shots, shots, "same trips, same map frames")

        await preview.update(selection, included: [], options: RecapComposerOptions(), unit: .metric, localeCode: "en")
        XCTAssertNil(preview.composer, "nothing ticked, nothing plays")
        XCTAssertEqual(preview.durationSeconds, 0)
    }

    func testNothingPlaysBeforeThePeriodIsPrepared() async {
        let preview = model(Counter())
        let (selection, _) = selection()
        await preview.update(selection, included: Set(selection.trips.map(\.candidate.id)), options: RecapComposerOptions(),
                             unit: .metric, localeCode: "en")
        XCTAssertNil(preview.composer)
    }

    func testThePeriodKeyNamesThePeriodAndItsWindow() {
        XCTAssertEqual(RecapLivePreviewModel.periodKey(selection().0), "week|2026-W48")
    }
}
