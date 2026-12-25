import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the Live chip, the Classic card and the invite card say what Android's do, and
/// the two cards render in light and dark, English and Hindi at the first accessibility size. Set
/// `TRACKME_RENDER_DIR` (as `TEST_RUNNER_TRACKME_RENDER_DIR`) to keep the PNGs.
@MainActor
final class LiveRideHomeCopyTests: XCTestCase {
    private func live(_ activity: LiveRideActivity = .cycle, riders: Int? = 3, watchers: Int? = 5) -> LiveRideState {
        var state = LiveRideState()
        state.status = .active
        state.role = .host
        state.activity = activity
        state.ridersCount = riders
        state.watchersCount = watchers
        return state
    }

    func testTheChipShowsCountsOrTheNounOnlyWhileLiveWithTheFlagOn() {
        XCTAssertEqual(LiveRideHomeCopy.chipText(live(), liveRideEnabled: true, localeCode: "en"), "3 riding · 5 watching")
        XCTAssertEqual(LiveRideHomeCopy.chipText(live(.walk, riders: nil, watchers: nil), liveRideEnabled: true, localeCode: "en"),
                       "live walk")
        XCTAssertNil(LiveRideHomeCopy.chipText(live(), liveRideEnabled: false, localeCode: "en"),
                     "flag off keeps today's Live sharing pill")
        var starting = live()
        starting.status = .starting
        XCTAssertNil(LiveRideHomeCopy.chipText(starting, liveRideEnabled: true, localeCode: "en"))
    }

    func testTheClassicCardShowsCountsWhileLiveAndTheSubtitleOtherwise() {
        XCTAssertEqual(LiveRideHomeCopy.homeCardLine(live(), localeCode: "en"), "3 riding · 5 watching")
        XCTAssertEqual(LiveRideHomeCopy.homeCardAction(live(), localeCode: "en"), "Manage live ride")
        let subtitle = "Share one link so people can watch or ride along."
        XCTAssertEqual(LiveRideHomeCopy.homeCardLine(live(riders: nil, watchers: nil), localeCode: "en"), subtitle,
                       "no counts yet keeps the subtitle, as on Android")
        XCTAssertEqual(LiveRideHomeCopy.homeCardLine(LiveRideState(), localeCode: "en"), subtitle)
        XCTAssertEqual(LiveRideHomeCopy.homeCardAction(LiveRideState(), localeCode: "en"), "Go live")
        XCTAssertEqual(LiveRideHomeCopy.homeCardCounts(live(), localeCode: "en"), "3 riding · 5 watching")
        XCTAssertNil(LiveRideHomeCopy.homeCardCounts(live(riders: nil, watchers: nil), localeCode: "en"))
        XCTAssertNil(LiveRideHomeCopy.homeCardCounts(LiveRideState(), localeCode: "en"))
    }

    func testTheInviteTitleNamesTheRiderAndTheActivity() {
        XCTAssertEqual(LiveRideHomeCopy.inviteTitle(riderName: "Asha", activity: .run, localeCode: "en"), "Asha started a live run")
        XCTAssertEqual(LiveRideHomeCopy.inviteTitle(riderName: "Asha", localeCode: "en"), "Asha started a live ride",
                       "cycle when the invite carries no activity, as on Android")
        XCTAssertNotEqual(LiveRideHomeCopy.inviteTitle(riderName: "Asha", localeCode: "hi"), "Asha started a live ride")
    }

    func testTheCardsRender() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        let invite = WatcherInboxInvite(sessionId: "sess_1", shareUrl: "https://trackme.shvms.in/live/sess_1",
                                        riderName: "Asha", startedAt: nil, expiresAt: nil)
        func draw<V: View>(_ view: V, _ name: String, scheme: ColorScheme, language: String, size: DynamicTypeSize) throws -> CGFloat {
            let saved = UserDefaults.standard.object(forKey: "appLanguage")
            UserDefaults.standard.set(language, forKey: "appLanguage")
            defer { UserDefaults.standard.set(saved, forKey: "appLanguage") }
            let renderer = ImageRenderer(content: view
                .frame(width: 390)
                .padding()
                .background(Color(UIColor.systemGroupedBackground))
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, size))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage, name)
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(name).png"))
            }
            return image.size.height
        }
        let inviteEn = try draw(LiveRideInviteCard(invite: invite, activity: .run, localeCode: "en", onWatch: {}),
                                "ios_live_ride_invite_light_en", scheme: .light, language: "en", size: .large)
        let inviteHi = try draw(LiveRideInviteCard(invite: invite, activity: .run, localeCode: "hi", onWatch: {}),
                                "ios_live_ride_invite_dark_hi_ax1", scheme: .dark, language: "hi", size: .accessibility1)
        XCTAssertGreaterThan(inviteEn, 60)
        XCTAssertGreaterThan(inviteHi, inviteEn, "Hindi at accessibility size grows instead of clipping")

        let card = try draw(ClassicLiveRideCard(liveRideActive: true,
                                                countsLine: LiveRideHomeCopy.homeCardLine(live(), localeCode: "en"),
                                                onOpenLiveRide: {}),
                            "ios_live_ride_classic_card_live_dark_en", scheme: .dark, language: "en", size: .large)
        XCTAssertGreaterThan(card, 100)
    }
}
