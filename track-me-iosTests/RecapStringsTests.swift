import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): the recap's text mirrors Android #87's `recap*` set in all seven languages.
@MainActor
final class RecapStringsTests: XCTestCase {
    private let languages = ["en", "de", "es", "fr", "hi", "ja", "zh-Hans"]

    func testEveryAndroidRecapIdHasAKey() {
        // Android's 31, with recapNotifTitle split into Week, Month and Year (Product, 25 Dec 21:17),
        // plus iOS's own recapSavedToPhotos (Android saves to Movies/TrackMe).
        XCTAssertEqual(RecapStrings.keys.count, 34)
        XCTAssertEqual(RecapStrings.text("recapSavedToPhotos", localeCode: "de"), "In Fotos gespeichert")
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
        XCTAssertEqual(RecapStrings.text("recapNotifTitleYear", localeCode: "ja"), "%1$@年のリキャップ動画ができました")
        XCTAssertEqual(RecapStrings.text("recapNotifTitleMonth", localeCode: "fr"), "Votre récap mensuel est prêt : %1$@")
        // Product, 25 Dec 22:16: the Monday reminder is about the week that just ended ("last week's").
        XCTAssertEqual(RecapStrings.text("recapNotifTitleWeek", localeCode: "ja"), "先週のリキャップ動画ができました")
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
        XCTAssertEqual(RecapStrings.format("recapNotifTitleMonth", localeCode: "en", "December"), "Your December recap is ready")
        XCTAssertEqual(RecapStrings.format("recapNotifTitleYear", localeCode: "de", "2026"), "Dein Rückblick 2026 ist fertig")
    }

    /// §13: the add-only Photos permission now names recap videos too, using the app's word for
    /// "recap" in each language (Product, 25 Dec).
    func testThePhotosPermissionNamesRecapVideosInEveryLanguage() throws {
        let expected = [
            "en": "TrackMe saves your share cards and recap videos to Photos.",
            "de": "TrackMe speichert deine Karten zum Teilen und deine Rückblick-Videos in Fotos.",
            "es": "TrackMe guarda en Fotos tus tarjetas para compartir y tus videos resumen.",
            "fr": "TrackMe enregistre vos cartes de partage et vos vidéos récap dans Photos.",
            "hi": "TrackMe आपके शेयर कार्ड और रीकैप वीडियो फ़ोटो में सेव करता है।",
            "ja": "TrackMeは共有カードとリキャップ動画を「写真」に保存します。",
            "zh-Hans": "TrackMe 会将你的分享卡片和回顾视频存储到“照片”。",
        ]
        let bundle = Bundle(for: RecapFrameComposer.self)
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") as? String, expected["en"])
        for (language, text) in expected where language != "en" {
            let path = try XCTUnwrap(bundle.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: language), language)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], language)
            XCTAssertEqual(table["NSPhotoLibraryAddUsageDescription"], text, language)
        }
    }
}
