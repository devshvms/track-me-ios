import XCTest
@testable import track_me_ios

/// TASK-439 / SCOPE_1.9.7 D1: Ride Details showed "Share Card & Video", the "Finish" map marker
/// and the "Altitude" chart series in English in every language. Two of the keys were missing
/// from the catalog and "Finish" had no translations. The values match Android's
/// `shareCardAndVideo`, `mapFinish` and `elevation`.
final class RideDetailsTranslationTests: XCTestCase {
    private let keys = ["Share Card & Video", "Finish", "Altitude"]
    private let locales = ["de", "es", "fr", "hi", "ja", "zh-Hans"]

    func testRideDetailsStringsAreTranslatedInEveryShippedLanguage() throws {
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("track-me-ios/Localizable.xcstrings")
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        )
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for locale in locales {
                let unit = (localizations[locale] as? [String: Any])?["stringUnit"] as? [String: Any]
                XCTAssertEqual(unit?["state"] as? String, "translated", "\(locale) \(key)")
                XCTAssertFalse((unit?["value"] as? String ?? "").isEmpty, "\(locale) \(key)")
            }
        }
    }

    func testRideDetailsStringsResolveInTheChosenLanguage() {
        XCTAssertEqual(LocalizationHelper.localized("Share Card & Video", localeCode: "de"), "Karte & Video teilen")
        XCTAssertEqual(LocalizationHelper.localized("Finish", localeCode: "de"), "Ziel")
        XCTAssertEqual(LocalizationHelper.localized("Altitude", localeCode: "de"), "Höhe")
        XCTAssertEqual(LocalizationHelper.localized("Share Card & Video", localeCode: "hi"), "कार्ड और वीडियो शेयर करें")
        XCTAssertEqual(LocalizationHelper.localized("Finish", localeCode: "hi"), "समाप्ति")
        XCTAssertEqual(LocalizationHelper.localized("Altitude", localeCode: "hi"), "ऊंचाई")
        XCTAssertEqual(LocalizationHelper.localized("Altitude", localeCode: "en"), "Altitude")
    }
}
