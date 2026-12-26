import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-458 / SCOPE_1.9.8 §16: the album (`#artboard-Postcards`) and an opened postcard
/// (`#artboard-PostcardOpen`) in dark and light, English and Hindi. Set
/// `TEST_RUNNER_TRACKME_RENDER_DIR` to save PNGs for the side-by-side.
@MainActor
final class PostcardRenderTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!

    override func setUp() {
        suiteName = "PostcardRenderTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    func testAlbumAndOpenPostcardRender() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir { try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true) }

        let catalog = try WorldCatalog.bundled()
        let store = PostcardStore(defaults: defaults, directory: directory)
        // As on the board: five unlocked, Plains Gate new, the sixth next.
        for id in ["lighthouse", "park", "oldtown"] { store.markSeen(id) }
        let gateDate = try XCTUnwrap(Calendar(identifier: .gregorian)
            .date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12)))
        store.recordUnlockIfAbsent("gate", at: gateDate)
        let minutes = catalog.checkpoints[5].minutes - 16
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: minutes,
                                      seenIds: store.seenIds(), unlockDates: store.unlockDates())
        XCTAssertEqual(Postcards.unlockedCount(states), 5)
        XCTAssertEqual(states[5].minutesToGo, 16)
        let fallbackURL = try XCTUnwrap(WorldFallbackFrame.url(now: gateDate, region: "IN"))
        let fallback = try XCTUnwrap(UIImage(contentsOfFile: fallbackURL.path))

        let previousLang = UserDefaults.standard.string(forKey: "appLanguage")
        defer {
            if let previousLang { UserDefaults.standard.set(previousLang, forKey: "appLanguage") }
            else { UserDefaults.standard.removeObject(forKey: "appLanguage") }
        }

        for (name, scheme, code) in [("dark_en", ColorScheme.dark, "en"), ("light_en", .light, "en"),
                                     ("dark_hi", .dark, "hi"), ("light_de", .light, "de")] {
            UserDefaults.standard.set(code, forKey: "appLanguage")
            let album = PostcardAlbumSection(states: states, store: store, fallback: fallback) { _ in }
                .padding(16)
                .frame(width: 402)
            .background(Color(uiColor: .systemGroupedBackground))
            .environment(\.colorScheme, scheme)
            .environment(\.locale, Locale(identifier: code))
            try write(album, "ios_postcards_album_\(name)", outDir)

            let gate = states[4]
            let framed = PostcardRenderer.render(
                picture: fallback, title: Postcards.name(gate.id),
                countText: Postcards.countText(gate, total: states.count),
                dateText: gate.unlockDate.map { Postcards.dateText($0, locale: Locale(identifier: code)) },
                line: Postcards.line(gate.id),
                locale: Locale(identifier: code))
            XCTAssertEqual(framed.size, CGSize(width: 1080, height: 1350))
            if let outDir, let png = framed.pngData() {
                try png.write(to: outDir.appendingPathComponent("ios_postcard_framed_\(code).png"))
            }
            let open = PostcardDetailView(state: gate, total: states.count, store: store, fallback: fallback,
                                          persona: .walk, track: { _ in }, preRendered: framed) {}
                .frame(width: 402, height: 874)
                .environment(\.locale, Locale(identifier: code))
            try write(open, "ios_postcard_open_\(name)", outDir)
        }
    }

    func testAll24PostcardLinesLocalizedAndScriptItalics() throws {
        let catalog = try WorldCatalog.bundled()
        let ids = catalog.checkpoints.map(\.id) + ["launch"]
        XCTAssertEqual(ids.count, 24)
        let previousLang = UserDefaults.standard.string(forKey: "appLanguage")
        defer {
            if let previousLang { UserDefaults.standard.set(previousLang, forKey: "appLanguage") }
            else { UserDefaults.standard.removeObject(forKey: "appLanguage") }
        }
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            UserDefaults.standard.set(code, forKey: "appLanguage")
            let expectedItalic = ["en", "es", "fr", "de"].contains(code)
            for id in ids {
                let line = Postcards.line(id)
                XCTAssertFalse(line.isEmpty, "Missing postcardLine_\(id) for \(code)")
                XCTAssertEqual(Postcards.isItalicLine(line, locale: Locale(identifier: code)), expectedItalic, "\(code):\(id)")
                XCTAssertEqual(Postcards.isItalicLine(line, locale: Locale(identifier: "en")), expectedItalic, "script \(code):\(id)")
            }
        }
    }

    private func write(_ view: some View, _ name: String, _ outDir: URL?) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage, name)
        XCTAssertGreaterThan(image.size.width, 0, name)
        if let outDir, let png = image.pngData() {
            try png.write(to: outDir.appendingPathComponent("\(name).png"))
        }
    }
}
