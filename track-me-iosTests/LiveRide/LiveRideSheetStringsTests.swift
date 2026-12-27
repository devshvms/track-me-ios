import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the share and join sheets' text is Product's STRINGS_1.9.8_LIVE_RIDE.md, word
/// for word, in all seven languages.
@MainActor
final class LiveRideSheetStringsTests: XCTestCase {
    private let languages = ["en", "de", "es", "fr", "hi", "ja", "zh-Hans"]

    private var allKeys: [String] {
        LiveRideSheetStrings.ids + LiveRideSheetStrings.pluralIds.flatMap { ["\($0).one", "\($0).other"] }
    }

    func testEveryKeyIsInTheCatalogInEveryLanguage() {
        XCTAssertEqual(allKeys.count, 44, "STRINGS_1.9.8_LIVE_RIDE.md, with liveShareManageWatchers (09:15) and the watch-only pair (27 Dec 08:06)")
        for key in allKeys {
            for language in languages {
                // A key missing from the catalog comes back as itself.
                XCTAssertNotEqual(LiveRideSheetStrings.text(key, localeCode: language), key, "\(key) \(language)")
            }
        }
    }

    func testPlaceholdersMatchEnglishInEveryLanguage() throws {
        let pattern = try NSRegularExpression(pattern: "%[0-9]+\\$[@ds]")
        func placeholders(_ text: String) -> [String] {
            pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap { Range($0.range, in: text).map { String(text[$0]) } }.sorted()
        }
        for key in allKeys {
            let english = placeholders(LiveRideSheetStrings.text(key, localeCode: "en"))
            XCTAssertFalse(english.contains("%1$s"), "\(key) still has Android's %1$s")
            for language in languages {
                XCTAssertEqual(placeholders(LiveRideSheetStrings.text(key, localeCode: language)), english, "\(key) \(language)")
            }
        }
    }

    func testTextsAreProductsWordForWord() {
        XCTAssertEqual(LiveRideSheetStrings.text("liveShareTitle", localeCode: "en"), "Share this ride")
        XCTAssertEqual(LiveRideSheetStrings.text("liveShareStop", localeCode: "de"), "Teilen beenden")
        XCTAssertEqual(LiveRideSheetStrings.text("liveJoinLive", localeCode: "es"), "En vivo")
        XCTAssertEqual(LiveRideSheetStrings.text("liveShareLetJoinSub", localeCode: "ja"), "オフにすると見るだけになります")
        XCTAssertEqual(LiveRideSheetStrings.joinAction(.bike, localeCode: "de"), "Mitfahren")
        XCTAssertEqual(
            LiveRideSheetStrings.shareBody(.car, localeCode: "en"),
            "Anyone with the link can watch you on a map. Friends with TrackMe can also join and drive with you."
        )
        XCTAssertEqual(
            LiveRideSheetStrings.shareBody(.run, localeCode: "de"),
            "Alle mit dem Link sehen dich auf einer Karte. Freunde mit TrackMe können auch mitlaufen."
        )
    }

    func testTitlesUseTheHostsFirstNameOrTheNoNameTitle() {
        XCTAssertEqual(LiveRideSheetStrings.joinTitle(.cycle, hostFirstName: "Neha", localeCode: "en"), "Neha's live ride")
        XCTAssertEqual(LiveRideSheetStrings.joinTitle(.cycle, hostFirstName: "Neha", localeCode: "ja"), "Nehaのライブライド")
        XCTAssertEqual(LiveRideSheetStrings.joinTitle(.walk, hostFirstName: nil, localeCode: "en"), "Live walk")
        XCTAssertEqual(LiveRideSheetStrings.joinTitle(.run, hostFirstName: "  ", localeCode: "es"), "Carrera en vivo")
    }

    func testPluralFormsFollowCLDR() {
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(1, languageCode: "en"), .one)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(0, languageCode: "en"), .other)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(2, languageCode: "de"), .other)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(0, languageCode: "fr"), .one)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(0, languageCode: "hi"), .one)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(1, languageCode: "ja"), .other)
        XCTAssertEqual(LiveRideSheetStrings.pluralForm(1, languageCode: "zh-Hans"), .other)
    }

    func testCountsAndTheNotifySubtitleReadAsPlurals() {
        XCTAssertEqual(LiveRideSheetStrings.notifySubtitle(trustedWatchers: 1, localeCode: "en"),
                       "1 person gets a notice when you stop", "promises only the notice at stop (Product, 09:07)")
        XCTAssertEqual(LiveRideSheetStrings.notifySubtitle(trustedWatchers: 2, localeCode: "en"),
                       "2 people get a notice when you stop")
        XCTAssertEqual(LiveRideSheetStrings.notifySubtitle(trustedWatchers: 2, localeCode: "ja"), "終了時に2人へ通知されます")
        XCTAssertEqual(LiveRideSheetStrings.ridersLabel(.cycle, count: 1, localeCode: "fr"), "1 roule")
        XCTAssertEqual(LiveRideSheetStrings.ridersLabel(.cycle, count: 2, localeCode: "fr"), "2 roulent")
        XCTAssertEqual(LiveRideSheetStrings.watchersLabel(count: 3, localeCode: "de"), "3 schauen zu")
        XCTAssertEqual(LiveRideSheetStrings.watchersLabel(count: -4, localeCode: "en"), "0 watching")
        // Latin digits in every language, as on Android.
        XCTAssertTrue(LiveRideSheetStrings.notifySubtitle(trustedWatchers: 2, localeCode: "hi").hasPrefix("2 "))
    }

    func testElapsedTimeReadsInMinutesThenHoursAndMinutes() {
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 18, localeCode: "en"), "18 min", "the board's \"18 min\"")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 0, localeCode: "en"), "0 min")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: -3, localeCode: "en"), "0 min")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 65, localeCode: "en"), "1 hr 5 min")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 120, localeCode: "en"), "2 hr")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 18, localeCode: "de"), "18 Min.")
        XCTAssertEqual(LiveRideSheetStrings.elapsed(minutes: 65, localeCode: "ja"), "1時間 5分")
        XCTAssertEqual(LiveRideSheetStrings.text("liveShareManageWatchers", localeCode: "en"), "Manage trusted watchers")
        // The app's own words for its "Trusted Watchers" list (Product, 09:15).
        XCTAssertEqual(LiveRideSheetStrings.text("liveShareManageWatchers", localeCode: "de"), "Vertrauenswürdige Kontakte verwalten")
    }
}
