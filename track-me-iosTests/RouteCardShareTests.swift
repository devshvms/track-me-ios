import XCTest
@testable import track_me_ios

final class RouteCardShareTests: XCTestCase {

    func testResolveShareChannel_mapsKnownActivityTypesCoarsely() {
        XCTAssertEqual(TelemetryManager.resolveShareChannel("net.whatsapp.WhatsApp.ShareExtension"), "whatsapp")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.burbn.instagram.shareextension"), "instagram")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("ph.telegra.Telegraph.Share"), "telegram")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.atebits.Tweetie2.ShareExtension"), "x")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.PostToTwitter"), "x")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.strava.stravalink"), "strava")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.PostToFacebook"), "facebook")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.Message"), "sms")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.Mail"), "email")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.AirDrop"), "airdrop")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.apple.UIKit.activity.CopyToPasteboard"), "copy")
        XCTAssertEqual(TelemetryManager.resolveShareChannel("com.unknown.random.share"), "other")
        XCTAssertEqual(TelemetryManager.resolveShareChannel(nil), "unknown")
        XCTAssertEqual(TelemetryManager.resolveShareChannel(""), "unknown")
    }

    func testReplayDeepLinkValidation() {
        XCTAssertTrue(ReplayDeepLink.isTrackMeLink("https://trackme.shvms.in/r/abc12345"))
        XCTAssertFalse(ReplayDeepLink.isTrackMeLink(nil))
        XCTAssertFalse(ReplayDeepLink.isTrackMeLink("https://trackme.shvms.in/r/"))
        XCTAssertFalse(ReplayDeepLink.isTrackMeLink("https://example.com/r/abc12345"))
    }

    @MainActor
    func testWeeklyRecapCardRendersValid1080Png() {
        let recap = WeeklyRecap(
            weekKey: "2026-W50",
            weekStartEpochDay: 20795,
            rideCount: 4,
            distanceMeters: 28_400,
            streakWeeks: 2
        )
        let image = WeeklyRecapView.renderRecapCard(
            recap: recap,
            unit: .metric,
            streakLine: "2 weeks active in a row"
        )
        XCTAssertEqual(Int(image.size.width), 1080)
        XCTAssertEqual(Int(image.size.height), 1080)
        let data = image.pngData()
        XCTAssertNotNil(data)
        XCTAssertGreaterThan(data?.count ?? 0, 1000)
    }

    func testShareSheetPayloadCarriesItemsKindAndUniqueIdentity() {
        let payloadA = ShareSheetPayload(activityItems: ["card", "caption"], artifactKind: "weekly_recap")
        let payloadB = ShareSheetPayload(activityItems: ["card", "caption"], artifactKind: "weekly_recap")

        XCTAssertNotEqual(payloadA.id, payloadB.id)
        XCTAssertEqual(payloadA.artifactKind, "weekly_recap")
        XCTAssertEqual(payloadA.activityItems.count, 2)
    }

    func testGPXExporterSanitizesUnsafeAndEmptyTitles() {
        let cases: [(title: String?, expectedFileName: String)] = [
            ("Morning Loop", "Morning_Loop.gpx"),
            ("   ", "TrackMe_Ride.gpx"),
            (nil, "TrackMe_Ride.gpx"),
            ("../Morning / Ride: 1", "-Morning_-_Ride-_1.gpx"),
        ]

        var generatedURLs: [URL] = []
        defer {
            generatedURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        }

        for testCase in cases {
            let ride = Ride(startTime: Date(), title: testCase.title)
            let url = GPXExporter.generateGPX(from: ride)
            XCTAssertNotNil(url)
            if let url {
                generatedURLs.append(url)
                XCTAssertEqual(url.lastPathComponent, testCase.expectedFileName)
                XCTAssertFalse(url.lastPathComponent.hasPrefix("."))
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            }
        }
    }
}
