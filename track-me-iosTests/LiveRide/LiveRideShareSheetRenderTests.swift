import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the share sheet draws a live host with watchers, the start before a ride, and a
/// signed-out rider mid-ride in Hindi at the first accessibility size. Set `TRACKME_RENDER_DIR`
/// (as `TEST_RUNNER_TRACKME_RENDER_DIR`) to keep the PNGs.
@MainActor
final class LiveRideShareSheetRenderTests: XCTestCase {
    private let watchers = [
        TrustedWatcher(uid: "u1", displayName: "Meera", photoUrl: nil, autoNotify: true, addedAtMillis: 0),
        TrustedWatcher(uid: "u2", displayName: "Kabir", photoUrl: nil, autoNotify: true, addedAtMillis: 0),
    ]

    private func render(_ state: LiveRideSharePresentation, watchers: [TrustedWatcher], scheme: ColorScheme,
                        size: DynamicTypeSize) -> UIImage? {
        let scene = LiveRideShareSheetContent(
            state: state, trustedWatchers: watchers,
            durationMinutes: .constant(LiveRideSharePresentation.defaultDurationMinutes),
            shareLiveEnabled: .constant(true),
            onStart: { _ in }, onStopOrLeave: {}, onShareLink: {}, onCopyLink: {}, onInviteWatcher: {},
            onToggleWatcherAutoNotify: { _, _ in }, onRequestRemove: { _ in }
        )
        .frame(width: 390)
        .background(Color(UIColor.systemBackground))
        .environment(\.colorScheme, scheme)
        .environment(\.dynamicTypeSize, size)
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        return renderer.uiImage
    }

    func testTheSheetRendersLiveSetupAndSignedOut() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        var live = LiveRideState()
        live.status = .active
        live.role = .host
        live.activity = .cycle
        live.shareLink = "https://trackme.shvms.in/live/sess_1?invite=AbCdEfGhIjKlMnOpQrStUv"
        live.ridersCount = 3
        live.watchersCount = 5
        live.notifiedWatchersCount = 2

        let looks: [(name: String, state: LiveRideSharePresentation, watchers: [TrustedWatcher], scheme: ColorScheme, size: DynamicTypeSize)] = [
            ("ios_live_ride_share_active_light_en", LiveRideSharePresentation(
                state: live, activity: .cycle, isAuthenticated: true, isRecordingActive: true,
                offersRideWithoutLive: false, shareLiveEnabled: true, autoNotifyWatchers: 2, localeCode: "en"),
             watchers, .light, .large),
            ("ios_live_ride_share_active_dark_en", LiveRideSharePresentation(
                state: live, activity: .cycle, isAuthenticated: true, isRecordingActive: true,
                offersRideWithoutLive: false, shareLiveEnabled: true, autoNotifyWatchers: 2, localeCode: "en"),
             watchers, .dark, .large),
            ("ios_live_ride_share_setup_dark_en", LiveRideSharePresentation(
                state: LiveRideState(), activity: .walk, isAuthenticated: true, isRecordingActive: false,
                offersRideWithoutLive: true, shareLiveEnabled: true, localeCode: "en"), [], .dark, .large),
            ("ios_live_ride_share_signed_out_dark_hi_ax1", LiveRideSharePresentation(
                state: LiveRideState(), activity: .run, isAuthenticated: false, isRecordingActive: true,
                offersRideWithoutLive: false, shareLiveEnabled: true, localeCode: "hi"), [], .dark, .accessibility1),
        ]
        var heights: [String: CGFloat] = [:]
        for look in looks {
            let image = try XCTUnwrap(render(look.state, watchers: look.watchers, scheme: look.scheme, size: look.size), look.name)
            heights[look.name] = image.size.height
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(look.name).png"))
            }
        }
        let setup = try XCTUnwrap(heights["ios_live_ride_share_setup_dark_en"])
        XCTAssertGreaterThan(setup, 400, "header, switch, durations, note, start and the watchers section")
        XCTAssertGreaterThan(try XCTUnwrap(heights["ios_live_ride_share_signed_out_dark_hi_ax1"]), setup,
                             "Hindi at accessibility size wraps instead of clipping")
        XCTAssertGreaterThan(try XCTUnwrap(heights["ios_live_ride_share_active_light_en"]), 350)
    }
}
