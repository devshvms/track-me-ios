import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): Live ride's text mirrors Android #90's `liveRide*` set in all seven languages.
@MainActor
final class LiveRideStringsTests: XCTestCase {
    private let languages = ["en", "de", "es", "fr", "hi", "ja", "zh-Hans"]

    func testEveryAndroidLiveRideIdHasAKey() {
        XCTAssertEqual(LiveRideStrings.keys.count, 35, "Android #90's 32 liveRide* strings + 3 Until ride stops strings (#129)")
        XCTAssertTrue(LiveRideStrings.keys.keys.allSatisfy { $0.hasPrefix("liveRide") || $0.hasPrefix("liveShareUntilRideStops") })
    }

    func testEveryStringIsTranslatedInEveryLanguage() {
        for (id, key) in LiveRideStrings.keys {
            let english = LiveRideStrings.text(id, localeCode: "en")
            XCTAssertEqual(english, key, id)
            for language in languages where language != "en" {
                let value = LiveRideStrings.text(id, localeCode: language)
                XCTAssertNotNil(value)
                XCTAssertNotEqual(value, english, "\(id) in \(language) falls back to English")
            }
        }
    }

    func testPlaceholdersMatchEnglishInEveryLanguage() throws {
        let pattern = try NSRegularExpression(pattern: "%[0-9]+\\$[@d]")
        func placeholders(_ text: String) -> [String] {
            pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap { Range($0.range, in: text).map { String(text[$0]) } }.sorted()
        }
        for id in LiveRideStrings.keys.keys {
            let english = placeholders(try XCTUnwrap(LiveRideStrings.text(id, localeCode: "en")))
            for language in languages {
                XCTAssertEqual(placeholders(try XCTUnwrap(LiveRideStrings.text(id, localeCode: language))), english, "\(id) \(language)")
            }
        }
    }

    func testTextsAreAndroidsWordForWord() {
        XCTAssertEqual(LiveRideStrings.text("liveRideTitle", localeCode: "de"), "Live-Fahrt")
        XCTAssertEqual(LiveRideStrings.text("liveRideJoinRide", localeCode: "fr"), "Rejoindre et rouler")
        XCTAssertEqual(LiveRideStrings.text("liveRideRidingSegment", localeCode: "ja"), "%1$d人がライド中")
        XCTAssertEqual(LiveRideStrings.text("liveRideHostLiveHeader", localeCode: "hi"), "%1$@ की %2$@")
        XCTAssertEqual(LiveRideStrings.text("liveRideDurationLimitNote", localeCode: "en"),
                       "Live ride links stay active for up to 4 hours.")
        XCTAssertEqual(LiveRideStrings.maxCoupledDurationMinutes, 240)
    }

    func testWordingFollowsTheHostsActivity() {
        // §14 (shvm, 24 Dec): walk, run, ride (cycle and bike) or drive.
        XCTAssertEqual(LiveRideStrings.joinAction(.walk, localeCode: "en"), "Join and walk")
        XCTAssertEqual(LiveRideStrings.joinAction(.run, localeCode: "en"), "Join and run")
        XCTAssertEqual(LiveRideStrings.joinAction(.cycle, localeCode: "en"), "Join and ride")
        XCTAssertEqual(LiveRideStrings.joinAction(.bike, localeCode: "en"), "Join and ride")
        XCTAssertEqual(LiveRideStrings.joinAction(.car, localeCode: "en"), "Join and drive")
        XCTAssertEqual(LiveRideStrings.liveNoun(.walk, localeCode: "en"), "live walk")
        XCTAssertEqual(LiveRideStrings.liveNoun(.bike, localeCode: "en"), "live ride")
        XCTAssertEqual(LiveRideStrings.liveNoun(.car, localeCode: "en"), "live drive")
        XCTAssertEqual(
            LiveRideStrings.format("liveRideInviteCardTitle", localeCode: "en", "Asha", LiveRideStrings.liveNoun(.run, localeCode: "en")),
            "Asha started a live run"
        )
    }

    func testCountsReadAsAndroidsAndHideWhatIsUnknown() {
        XCTAssertEqual(LiveRideStrings.formatCounts(.walk, riders: 2, watchers: 3, localeCode: "en"), "2 walking · 3 watching")
        XCTAssertEqual(LiveRideStrings.formatCounts(.cycle, riders: 4, watchers: nil, localeCode: "en"), "4 riding")
        XCTAssertEqual(LiveRideStrings.formatCounts(.car, riders: nil, watchers: 1, localeCode: "en"), "1 watching")
        XCTAssertNil(LiveRideStrings.formatCounts(.run, riders: nil, watchers: nil, localeCode: "en"),
                     "unknown counts hide the line, never a made-up zero")
        XCTAssertEqual(LiveRideStrings.formatCounts(.run, riders: -1, watchers: 0, localeCode: "en"), "0 running · 0 watching")
        XCTAssertEqual(LiveRideStrings.formatCounts(.walk, riders: 2, watchers: 3, localeCode: "de"), "2 gehen · 3 schauen zu")
    }
}
