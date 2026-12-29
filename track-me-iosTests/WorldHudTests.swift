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

    private func content(_ minutes: Double, week: (Int, Int) = (0, 3), lang: String = "en") -> WorldHudContent {
        WorldHudContent(progress: catalog.progress(atMinutes: minutes), catalog: catalog,
                        weekDone: week.0, weekGoal: week.1, localeCode: lang)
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
        XCTAssertEqual(hud.levelFraction, 0)
        XCTAssertEqual(hud.accessibilitySummary, "Starter, The Coast. Next: Lighthouse in 10 minutes. 0 of 3 outings this week.")
        XCTAssertEqual(hud.labels, .init(history: "History", settings: "Settings", thisWeek: "This week", changeActivity: "Change activity"))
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
        XCTAssertEqual(hud.labels.history, WorldStrings.text("navHistory", localeCode: "de"))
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

    func testLevelRingTracksTheCurrentLevel() {
        // Level 2 runs from 120 to 600 minutes, as the canvas's "164 of 600 minutes" badge.
        XCTAssertEqual(content(164).levelIndex, 1)
        XCTAssertEqual(content(164).levelFraction, 44.0 / 480.0, accuracy: 0.0001)
        XCTAssertEqual(content(120).levelFraction, 0, accuracy: 0.0001)
        XCTAssertEqual(content(1_000_000).levelFraction, 1, "the top level stays full")
    }

    func testKickerLetterSpacingIsLatinOnly() {
        typealias Hud = WorldHudStyle
        XCTAssertEqual(Hud.kickerTracking(for: "NEXT CHECKPOINT"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "NÄCHSTER CHECKPOINT"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "PROCHAIN POINT D'ÉTAPE"), 1.3)
        XCTAssertEqual(Hud.kickerTracking(for: "शिखर"), 0)
        XCTAssertEqual(Hud.kickerTracking(for: "次のチェックポイント"), 0)
        XCTAssertEqual(Hud.kickerTracking(for: "下一个检查点"), 0)
    }

    /// The 2027 Home cards as the app builds them (Product 13:10: a German render showed English).
    private func homeCards(_ lang: String) throws -> (lastTrip: WorldTripPostcard, weekLines: [String], chip: String) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9)))
        let kicker = try XCTUnwrap(WorldStrings.text("hud_last_trip_kicker", localeCode: lang))
        let trip = WorldTripPostcard.make(WorldLastTrip(persona: .walk, distanceMeters: 3200, startedAt: sunday),
                                          kickerFormat: kicker, unit: .metric, localeCode: lang, calendar: calendar)
        let duration = String(format: LocalizationHelper.localized("%@h %@m", localeCode: lang), "1", "42")
        return (trip, [UnitFormatter.distance(meters: 24_600, unit: .metric, decimals: 1), duration],
                LocalizationHelper.localized(RidePersona.walk.displayName, localeCode: lang))
    }

    func testHomeCardsSpeakEveryLanguage() throws {
        let english = try homeCards("en")
        XCTAssertEqual(english.lastTrip.kicker, "Last trip · Sun")
        XCTAssertTrue(english.lastTrip.title.hasPrefix("Walk · "), english.lastTrip.title)
        for lang in ["es", "fr", "de", "hi", "ja", "zh-Hans"] {
            let cards = try homeCards(lang)
            XCTAssertNotEqual(cards.lastTrip.kicker, english.lastTrip.kicker, lang)
            XCTAssertFalse(cards.lastTrip.title.hasPrefix("Walk"), "\(lang): \(cards.lastTrip.title)")
            XCTAssertNotEqual(cards.chip, "Walk", lang)
        }
        XCTAssertEqual(try homeCards("de").lastTrip.kicker, "Letzte Aktivität · So")
    }

    func testRenderedHudForVisualReview() throws {
        // The desert one also shows TASK-458's new-postcard dot on the level badge.
        // TASK-468: "hud-en-live-invite" shows a watcher's Live ride card under the top row (GamifiedLive.jpg).
        for (name, minutes, lang, newPostcard) in [("hud-en-day0", 0.0, "en", false), ("hud-de-desert-new-postcard", 2600.0, "de", true),
                                                   ("hud-hi-summit", 9000.0, "hi", false), ("hud-en-live-invite", 0.0, "en", false)] {
            let liveInvite = name == "hud-en-live-invite"
                ? WatcherInboxInvite(sessionId: "sess_1", shareUrl: "https://trackme.shvms.in/live/sess_1",
                                     riderName: "Asha", startedAt: nil, expiresAt: nil)
                : nil
            // The cards come from the app's own code in each language; the recap card (English
            // sample text) shows only in the English render, with its X (Product 28 Dec).
            let cards = try homeCards(lang)
            let view = WorldHudView(
                content: content(minutes, week: (1, 3), lang: lang),
                lastTrip: cards.lastTrip,
                weekLines: cards.weekLines,
                topCard: lang == "en" && liveInvite == nil
                    ? WorldTopCard(title: "Your December recap is ready", detail: "1,243 km · 8 trips · 2 countries",
                                   actionTitle: "Watch", accessibilityLabel: "Your December recap is ready",
                                   closeLabel: "Close")
                    : nil,
                hasNewPostcard: newPostcard,
                liveInvite: liveInvite,
                toggle: {
                    HStack(spacing: 4) {
                        Text(verbatim: "2026").padding(.horizontal, 16).frame(minHeight: 44)
                        Text(verbatim: "2027").padding(.horizontal, 16).frame(minHeight: 44)
                            .background(Capsule().fill(Color(red: 0.16, green: 0.71, blue: 0.96))).foregroundStyle(.black)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .padding(3)
                    .background(Capsule().fill(Color.black.opacity(0.8)))
                },
                activityChip: {
                    Label { Text(verbatim: cards.chip) } icon: { Image(systemName: "figure.walk") }
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Capsule().fill(Color.black.opacity(0.85)))
                }
            ) {
                Circle()
                    .fill(RadialGradient(colors: [Color(red: 0.38, green: 0.80, blue: 0.98), Color(red: 0.05, green: 0.56, blue: 0.85)],
                                         center: .init(x: 0.5, y: 0.3), startRadius: 0, endRadius: 50))
                    .frame(width: 84, height: 84)
                    .overlay(Text(verbatim: LocalizationHelper.localized("Start", localeCode: lang)).font(.headline).foregroundStyle(.white))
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
