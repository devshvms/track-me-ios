import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the join sheet draws a join link, a watch-only link and an ended session, in light
/// and dark, in English and Hindi at the first accessibility size. Set `TRACKME_RENDER_DIR` (as
/// `TEST_RUNNER_TRACKME_RENDER_DIR`) to keep the PNGs.
@MainActor
final class LiveRideJoinSheetRenderTests: XCTestCase {
    private func snapshot(_ activity: LiveRideActivity, riders: Int?, watchers: Int?) -> LiveSessionSnapshot {
        LiveSessionSnapshot(
            sessionId: "sess_1", username: "Asha", status: "active",
            // Started 18 minutes ago, so the subtitle reads "Walk · 18 min · 0.0 km" as on the board.
            startedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-18 * 60 - 20)),
            stopReason: nil, endReason: nil, endedAt: nil, destination: nil, deadlineAt: nil,
            lastLocation: nil, path: [],
            liveRide: LiveRideMetadata(activity: activity, counts: LiveRideCounts(riders: riders, watchers: watchers))
        )
    }

    private func render(_ state: LiveRideJoinPresentation, scheme: ColorScheme, size: DynamicTypeSize) -> UIImage? {
        let scene = LiveRideJoinSheetContent(state: state, onWatch: { _ in }, onJoin: { _, _ in }, onSignIn: {}, onCancel: {})
            .frame(width: 390)
            .background(Color(UIColor.systemBackground))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        return renderer.uiImage
    }

    func testTheSheetRendersEachKindOfLink() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        let joinLink = LiveRideDeepLink(sessionId: "sess_1", inviteToken: "AbCdEfGhIjKlMnOpQrStUv")
        let watchLink = LiveRideDeepLink(sessionId: "sess_1")
        let looks: [(name: String, state: LiveRideJoinPresentation, scheme: ColorScheme, size: DynamicTypeSize)] = [
            ("ios_live_ride_join_light_en", LiveRideJoinPresentation(
                invite: joinLink, snapshot: snapshot(.walk, riders: 2, watchers: 3), isFetchingPreview: false,
                sessionEndedOrMissing: false, isAuthenticated: true, isJoining: false, errorMessage: nil, localeCode: "en"),
             .light, .large),
            ("ios_live_ride_watch_only_dark_en", LiveRideJoinPresentation(
                invite: watchLink, snapshot: snapshot(.cycle, riders: nil, watchers: nil), isFetchingPreview: false,
                sessionEndedOrMissing: false, isAuthenticated: true, isJoining: false, errorMessage: nil, localeCode: "en"),
             .dark, .large),
            ("ios_live_ride_join_dark_hi_ax1", LiveRideJoinPresentation(
                invite: joinLink, snapshot: snapshot(.run, riders: 1, watchers: 4), isFetchingPreview: false,
                sessionEndedOrMissing: false, isAuthenticated: false, isJoining: false,
                errorMessage: LiveRideStrings.text("liveRideJoinFailed", localeCode: "hi"), localeCode: "hi"),
             .dark, .accessibility1),
            ("ios_live_ride_ended_light_en", LiveRideJoinPresentation(
                invite: joinLink, snapshot: nil, isFetchingPreview: false,
                sessionEndedOrMissing: true, isAuthenticated: true, isJoining: false, errorMessage: nil, localeCode: "en"),
             .light, .large),
        ]
        var heights: [String: CGFloat] = [:]
        for look in looks {
            let image = try XCTUnwrap(render(look.state, scheme: look.scheme, size: look.size), look.name)
            heights[look.name] = image.size.height
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(look.name).png"))
            }
        }
        let join = try XCTUnwrap(heights["ios_live_ride_join_light_en"])
        XCTAssertGreaterThan(join, 250, "title, counts, consent, Join, Watch and Cancel")
        XCTAssertLessThan(try XCTUnwrap(heights["ios_live_ride_ended_light_en"]), join, "an ended session drops Join and Watch")
        XCTAssertGreaterThan(try XCTUnwrap(heights["ios_live_ride_join_dark_hi_ax1"]), join,
                             "Hindi at accessibility size wraps instead of clipping")
    }
}
