import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-456: the native HUD's text, and a rendered image of the HUD for visual review.
@MainActor
final class WorldHudTests: XCTestCase {
    private var catalog: WorldCatalog!

    override func setUpWithError() throws {
        catalog = try WorldCatalog.bundled()
    }

    private func content(_ minutes: Double, week: (Int, Int) = (0, 3), watchers: Int = 0, lang: String = "en") -> WorldHudContent {
        WorldHudContent(progress: catalog.progress(atMinutes: minutes), catalog: catalog,
                        weekDone: week.0, weekGoal: week.1, autoNotifyWatchers: watchers, localeCode: lang)
    }

    func testDayZeroInEnglishMatchesThePrototype() {
        let hud = content(0)
        XCTAssertEqual(hud.levelIndex, 0)
        XCTAssertEqual(hud.levelName, "Starter")
        XCTAssertEqual(hud.levelSubtitle, "The Coast · 1 of 23")
        XCTAssertEqual(hud.weekRingText, "0/3")
        XCTAssertEqual(hud.weekLabel, "this week")
        XCTAssertEqual(hud.nextKicker, "NEXT CHECKPOINT")
        XCTAssertEqual(hud.nextTitle, "Lighthouse")
        XCTAssertEqual(hud.nextDetail, "10 min to go")
        XCTAssertEqual(hud.segmentFraction, 0)
        XCTAssertNil(hud.cairnLine)
        XCTAssertNil(hud.liveShareBadge)
        XCTAssertEqual(hud.accessibilitySummary, "Starter, The Coast. Next: Lighthouse in 10 minutes. 0 of 3 outings this week.")
        XCTAssertEqual(hud.labels, .init(history: "History", groups: "Groups", liveShare: "Live share", community: "Community", settings: "Settings"))
    }

    func testMinutesToGoRoundUpAndTheBarTracksTheSegment() {
        let hud = content(9.5)
        XCTAssertEqual(hud.nextDetail, "1 min to go")
        XCTAssertEqual(hud.segmentFraction, 0.95, accuracy: 0.0001)
        XCTAssertEqual(content(45).segmentFraction, 0.5, accuracy: 0.0001, "park 30 → oldtown 60")
    }

    func testLongSegmentShowsTheNextCairnInGerman() {
        let hud = content(2600, week: (2, 3), lang: "de")
        XCTAssertEqual(hud.nextKicker, "NÄCHSTER CHECKPOINT")
        XCTAssertEqual(hud.nextTitle, WorldStrings.text("world_place_desertgate", localeCode: "de"))
        XCTAssertEqual(hud.nextDetail, "noch 280 Min.")
        XCTAssertEqual(hud.cairnLine, "Nächster Steinmann in 40 Min.")
        XCTAssertEqual(hud.levelSubtitle, "Rote Wüste · 14 von 23")
        XCTAssertEqual(hud.weekRingText, "2/3")
        XCTAssertEqual(hud.labels.groups, "Gruppen")
    }

    func testSummitShowsTheLaunchInsteadOfANextCheckpoint() {
        let hud = content(9000, week: (3, 3))
        XCTAssertEqual(hud.levelName, "Pathfinder")
        XCTAssertEqual(hud.nextKicker, "The Summit")
        XCTAssertEqual(hud.nextTitle, "Launch to the next world")
        XCTAssertNil(hud.nextDetail)
        XCTAssertEqual(hud.segmentFraction, 1)
        XCTAssertEqual(hud.accessibilitySummary, "Pathfinder, The Summit. Launch to the next world. 3 of 3 this week.")
    }

    func testWeeklyGoalStaysWithinTheCatalogBounds() {
        XCTAssertEqual(content(0, week: (-2, 0)).weekRingText, "0/1")
        XCTAssertEqual(content(0, week: (4, 9)).weekRingText, "4/7")
    }

    func testLiveShareBadgeCountsAutoNotifyWatchers() {
        let hud = content(0, watchers: 2)
        XCTAssertEqual(hud.liveShareBadge, 2)
        XCTAssertEqual(hud.liveShareBadgeAccessibility, "2 trusted watchers get an automatic alert")
        XCTAssertNil(content(0, watchers: -1).liveShareBadge)
    }

    func testKickerLetterSpacingIsLatinOnly() {
        typealias Hud = WorldHudView<EmptyView>
        XCTAssertEqual(Hud.kickerTracking(for: "NEXT CHECKPOINT"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "NÄCHSTER CHECKPOINT"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "PROCHAIN POINT D'ÉTAPE"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "शिखर"), 0)
        XCTAssertEqual(Hud.kickerTracking(for: "次のチェックポイント"), 0)
        XCTAssertEqual(Hud.kickerTracking(for: "下一个检查点"), 0)
    }

    func testRenderedHudForVisualReview() throws {
        for (name, minutes, lang) in [("hud-en-day0", 0.0, "en"), ("hud-de-desert", 2600.0, "de"), ("hud-hi-summit", 9000.0, "hi")] {
            let view = WorldHudView(content: content(minutes, week: (1, 3), watchers: 2, lang: lang)) {
                Circle()
                    .fill(RadialGradient(colors: [Color(red: 0.38, green: 0.80, blue: 0.98), Color(red: 0.05, green: 0.56, blue: 0.85)],
                                         center: .init(x: 0.5, y: 0.3), startRadius: 0, endRadius: 50))
                    .frame(width: 88, height: 88)
                    .overlay(Text(verbatim: "Start").font(.headline).foregroundStyle(.white))
            }
            .frame(width: 393, height: 852)
            .background(LinearGradient(colors: [Color(red: 0.10, green: 0.16, blue: 0.28), Color(red: 0.13, green: 0.30, blue: 0.22)],
                                       startPoint: .top, endPoint: .bottom))
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage, name)
            XCTAssertEqual(image.size.width, 393, accuracy: 1)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
