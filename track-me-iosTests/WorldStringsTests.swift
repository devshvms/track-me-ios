import XCTest
@testable import track_me_ios

/// TASK-460 (inside TASK-456): World strings in all 7 app languages, against Product's drafts.
///
/// `world-strings-v1.json` is a verbatim copy of `.ai/context/home-world-1.9.8/world-data/strings.json`.
/// Read from the repository so the file asserted against is the file a reviewer diffs.
@MainActor
final class WorldStringsTests: XCTestCase {
    private static let languages: [(app: String, draft: String)] = [
        ("en", "en"), ("de", "de"), ("es", "es"), ("fr", "fr"), ("hi", "hi"), ("ja", "ja"), ("zh-Hans", "zh"),
    ]

    private var drafts: [String: [String: String]]!

    override func setUpWithError() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: repoFile(
            "track-me-iosTests/Resources/world-strings-v1.json"))) as? [String: Any])
        drafts = try XCTUnwrap(json["strings"] as? [String: [String: String]])
    }

    func testEveryDraftIdHasACatalogKeyAndNothingElse() {
        XCTAssertEqual(drafts.count, 49)
        XCTAssertEqual(Set(WorldStrings.catalogKeys.keys), Set(drafts.keys))
    }

    func testEveryStringMatchesTheDraftInAll7Languages() {
        for (id, draft) in drafts where id != "hub_mode_walk" {
            for language in Self.languages {
                let expected = draft[language.draft]
                XCTAssertEqual(WorldStrings.forWorld(localeCode: language.app)[id], expected, "\(id) in \(language.app)")
            }
        }
    }

    func testModeChipUsesTheAppsExistingModeName() {
        // The draft's hi/ja "Walk" differ from today's mode chip; the app's wording wins so the
        // chip reads the same as the rest of the app. Flagged in the PR for the native check.
        for language in Self.languages {
            XCTAssertEqual(WorldStrings.text("hub_mode_walk", localeCode: language.app),
                           LocalizationHelper.localized("Walk", localeCode: language.app))
        }
        XCTAssertEqual(WorldStrings.text("hub_mode_walk", localeCode: "de"), "Gehen")
    }

    func testNonEnglishLanguagesAreActuallyTranslated() {
        // Guards against a catalog that silently falls back to English.
        XCTAssertEqual(WorldStrings.text("world_place_lighthouse", localeCode: "de"), "Leuchtturm")
        XCTAssertEqual(WorldStrings.text("world_place_lighthouse", localeCode: "ja"), "灯台")
        XCTAssertEqual(WorldStrings.text("world_place_lighthouse", localeCode: "zh-Hans"), "灯塔")
        XCTAssertEqual(WorldStrings.text("world_region_desert", localeCode: "hi"), drafts["world_region_desert"]?["hi"])
    }

    func testPlaceholdersAreIOSInTheAppAndPortableForTheWorld() {
        XCTAssertEqual(WorldStrings.text("world_min_to_go", localeCode: "en"), "%1$@ min to go")
        XCTAssertEqual(WorldStrings.forWorld(localeCode: "en")["world_min_to_go"], "%1$s min to go")
        let summary = WorldStrings.forWorld(localeCode: "fr")["world_a11y_summary"] ?? ""
        for n in 1...6 { XCTAssertTrue(summary.contains("%\(n)$s"), summary) }
        XCTAssertFalse(summary.contains("$@"), summary)
    }

    func testPlaceholderCountsMatchAcrossLanguages() {
        for id in drafts.keys {
            let counts = Self.languages.map { language in
                (WorldStrings.text(id, localeCode: language.app) ?? "").components(separatedBy: "$@").count
            }
            XCTAssertEqual(Set(counts).count, 1, "\(id): \(counts)")
        }
    }

    func testReusedLevelAndNavStringsResolve() {
        let world = WorldStrings.forWorld(localeCode: "de")
        XCTAssertEqual(WorldStrings.reusedKeys.count, 9)
        for id in WorldStrings.reusedKeys.keys {
            XCTAssertFalse((world[id] ?? "").isEmpty, id)
        }
        XCTAssertEqual(GamificationEngine.levels.map(\.nameKey),
                       (1...6).map { WorldStrings.reusedKeys["gamificationLevel\($0)"] })
        XCTAssertEqual(world.count, 49 + 9)
    }

    func testHudOnlyStringsResolveButStayOutOfTheWorld() {
        XCTAssertEqual(WorldStrings.text("hud_this_week", localeCode: "de"), "Diese Woche")
        XCTAssertEqual(WorldStrings.text("hud_change_activity", localeCode: "de"), "Aktivität ändern")
        let world = WorldStrings.forWorld(localeCode: "de")
        XCTAssertNil(world["hud_this_week"])
        XCTAssertNil(world["hud_change_activity"])
    }

    // MARK: Helpers

    private func repoFile(_ relativePath: String) throws -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<5 {
            let candidate = directory.appendingPathComponent(relativePath)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            directory = directory.deletingLastPathComponent()
        }
        throw XCTSkip("\(relativePath) not found")
    }
}
