import AVFoundation
import CoreLocation
import UIKit
import XCTest
@testable import track_me_ios

@MainActor
final class RecapVideoExportTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_796_000_000)
    private let small = VideoEncoderSpec(width: 72, height: 128, fps: 10, bitRate: 300_000)

    private func composer() async throws -> (RecapFrameComposer, Double) {
        func drive(_ meters: Double, _ latitude: Double) -> [GPSPoint] {
            stride(from: 0.0, through: meters, by: 50).enumerated().map { i, east in
                GPSPoint(latitude: latitude, longitude: 77.5 + east / 111_320, altitude: 0, accuracy: 5, speed: 10,
                         timestamp: start.addingTimeInterval(Double(i) * 5), isPaused: false)
            }
        }
        let trips = [RecapTripCandidate(id: UUID(), startedAt: start, distanceMeters: 20_000, persona: .cycling),
                     RecapTripCandidate(id: UUID(), startedAt: start.addingTimeInterval(86_400), distanceMeters: 30_000, persona: .carDrive)]
        let window = RecapWindow(period: .week, key: "2026-W48", start: start, end: start.addingTimeInterval(7 * 86_400))
        let selection = RecapSelection(window: window, trips: trips.enumerated().map { RecapSelection.Trip(candidate: $1, importanceRank: $0) },
                                       totalTrips: 2, totalMeters: 50_000, omittedTrips: 0,
                                       personaCounts: [.cycling: 1, .carDrive: 1], isEligible: true)
        let points = Dictionary(uniqueKeysWithValues: trips.enumerated().map { ($1.id, drive($1.distanceMeters, 12.9 + Double($0))) })
        let model = RecapLivePreviewModel(snapshot: { _, routes, _ in
            (UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in },
             routes.mapValues { $0.map { CGPoint(x: $0.longitude, y: $0.latitude) } })
        })
        await model.prepare(selection, points: { points[$0] ?? [] },
                            place: { _ in RecapPlace(city: "City", countryCode: "IN", countryName: "India") }, localeCode: "en")
        await model.update(selection, included: Set(trips.map(\.id)), options: RecapComposerOptions(), unit: .metric, localeCode: "en")
        let exportComposer = try XCTUnwrap(model.exportComposer())
        XCTAssertFalse(exportComposer === model.composer, "the export draws with a composer of its own")
        return (exportComposer, model.durationSeconds)
    }

    private func emptyDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("recap-export-test-\(UUID().uuidString)", isDirectory: true)
    }

    func testTheFileIsExactlyTheRecapsLength() async throws {
        let (composer, duration) = try await composer()
        let directory = emptyDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var progress: [Float] = []
        let url = try await RecapVideoExport.export(composer: composer, durationSeconds: duration, directory: directory, spec: small) {
            progress.append($0)
        }
        XCTAssertTrue(url.lastPathComponent.hasPrefix("TrackMe_Recap_"))
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(seconds, Double(RecapVideoExport.frameCount(durationSeconds: duration, fps: 10)) / 10, accuracy: 0.15)
        XCTAssertEqual(progress.last, 1)
        XCTAssertEqual(progress, progress.sorted(), "the bar only moves forward")
    }

    func testCancellingLeavesNoFile() async throws {
        let (composer, duration) = try await composer()
        let directory = emptyDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var task: Task<URL, Error>?
        task = Task {
            try await RecapVideoExport.export(composer: composer, durationSeconds: duration, directory: directory, spec: small) { p in
                if p > 0.1 { task?.cancel() }
            }
        }
        do {
            _ = try await task!.value
            XCTFail("expected the export to stop")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testFrameCountCoversTheWholeRecap() {
        XCTAssertEqual(RecapVideoExport.frameCount(durationSeconds: 50, fps: 30), 1_500)
        XCTAssertEqual(RecapVideoExport.frameCount(durationSeconds: 0.01, fps: 30), 1)
        XCTAssertEqual(RecapVideoExport.frameCount(durationSeconds: 0, fps: 30), 0)
        XCTAssertEqual(RecapVideoExport.frameCount(durationSeconds: .nan, fps: 30), 0)
        XCTAssertEqual(RecapVideoExport.spec, VideoEncoderSpec(width: 720, height: 1280, fps: 30, bitRate: 8_000_000))
    }

    func testTheShareLinkAndTargetsMatchAndroid() {
        XCTAssertEqual(RecapVideoExport.shareLink(.week), "https://trackme.shvms.in/?utm_campaign=recap_week")
        XCTAssertEqual(RecapVideoExport.shareLink(.year), "https://trackme.shvms.in/?utm_campaign=recap_year")
        XCTAssertEqual(RecapVideoExport.shareTarget(UIActivity.ActivityType.saveToCameraRoll.rawValue), .saved)
        XCTAssertEqual(RecapVideoExport.shareTarget("net.whatsapp.WhatsApp.ShareExtension"), .whatsapp)
        XCTAssertEqual(RecapVideoExport.shareTarget("com.burbn.instagram.shareextension"), .instagram)
        XCTAssertEqual(RecapVideoExport.shareTarget(UIActivity.ActivityType.message.rawValue), .other)
        XCTAssertEqual(RecapVideoExport.shareTarget(nil), .other)
    }
}
