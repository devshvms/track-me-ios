import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): the recap's text mirrors Android #87's `recap*` set in all seven languages.
@MainActor
final class RecapStringsTests: XCTestCase {
    private let languages = ["en", "de", "es", "fr", "hi", "ja", "zh-Hans"]

    func testEveryAndroidRecapIdHasAKey() {
        XCTAssertEqual(RecapStrings.keys.count, 31)
        XCTAssertTrue(RecapStrings.keys.keys.allSatisfy { $0.hasPrefix("recap") })
    }

    func testEveryStringIsTranslatedInEveryLanguage() {
        for (id, key) in RecapStrings.keys {
            let english = RecapStrings.text(id, localeCode: "en")
            XCTAssertEqual(english, key.hasPrefix("Recap: ") ? String(key.dropFirst("Recap: ".count)) : key, id)
            for language in languages where language != "en" {
                let value = RecapStrings.text(id, localeCode: language)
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
        for id in RecapStrings.keys.keys {
            let english = placeholders(try XCTUnwrap(RecapStrings.text(id, localeCode: "en")))
            for language in languages {
                XCTAssertEqual(placeholders(try XCTUnwrap(RecapStrings.text(id, localeCode: language))), english, "\(id) \(language)")
            }
        }
    }

    func testTextsAreAndroidsWordForWord() {
        XCTAssertEqual(RecapStrings.text("recapVideoTitle", localeCode: "de"), "Rückblick-Video")
        XCTAssertEqual(RecapStrings.text("recapNotifTitle", localeCode: "ja"), "%1$@のリキャップが完成しました")
        XCTAssertEqual(RecapStrings.text("recapEmptyGentle", localeCode: "en"), "Record at least 2 trips and 5 km in this period to create a recap video.")
        XCTAssertEqual(RecapStrings.text("recapPauseLabel", localeCode: "fr"), "Mettre en pause",
                       "the recap's own Pause, not the ride's")
        XCTAssertEqual(LocalizationHelper.localized("Pause", localeCode: "fr"), "Pause", "the ride's Pause is unchanged")
    }

    func testFormatsFillInTheAppLanguage() {
        XCTAssertEqual(RecapStrings.format("recapOutroStats", localeCode: "en", 8, 3, 2), "8 trips · 3 cities · 2 countries")
        XCTAssertEqual(RecapStrings.format("recapPeriodYear", localeCode: "en", 2026), "My 2026")
        XCTAssertEqual(RecapStrings.format("recapPeriodYear", localeCode: "de", 2026), "Mein 2026", "a year is never grouped")
        XCTAssertEqual(RecapStrings.format("recapExportingProgress", localeCode: "en", 40), "Creating video · 40%")
        XCTAssertEqual(RecapStrings.format("recapNotifTitle", localeCode: "en", "December"), "Your December recap is ready")
    }
}
