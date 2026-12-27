import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): the Settings card for recap reminders renders in light and dark, in English and
/// Hindi at the first accessibility size, and not at all while `rx_recap` is off. Set
/// `TRACKME_RENDER_DIR` (as `TEST_RUNNER_TRACKME_RENDER_DIR`) to keep the PNGs.
@MainActor
final class RecapReminderCardRenderTests: XCTestCase {
    private var savedLanguage: Any?

    override func setUp() {
        super.setUp()
        savedLanguage = UserDefaults.standard.object(forKey: "appLanguage")
    }

    override func tearDown() {
        UserDefaults.standard.set(savedLanguage, forKey: "appLanguage")
        super.tearDown()
    }

    private func render(_ card: RecapReminderCard, scheme: ColorScheme, language: String,
                        size: DynamicTypeSize) -> UIImage? {
        UserDefaults.standard.set(language, forKey: "appLanguage")
        let scene = card
            .frame(width: 390)
            .padding()
            .background(Color(UIColor.systemGroupedBackground))
            .environment(\.colorScheme, scheme)
            .environment(\.dynamicTypeSize, size)
            .environment(\.locale, Locale(identifier: language))
        let renderer = ImageRenderer(content: scene)
        renderer.scale = 2
        return renderer.uiImage
    }

    func testTheCardRendersInEveryLookAndIsHiddenWhileTheFlagIsOff() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        let looks: [(name: String, scheme: ColorScheme, language: String, size: DynamicTypeSize)] = [
            ("ios_recap_reminder_card_light_en", .light, "en", .large),
            ("ios_recap_reminder_card_dark_hi_ax1", .dark, "hi", .accessibility1),
        ]
        var heights: [CGFloat] = []
        for look in looks {
            let image = try XCTUnwrap(render(RecapReminderCard(recapEnabled: true), scheme: look.scheme,
                                             language: look.language, size: look.size), look.name)
            heights.append(image.size.height)
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(look.name).png"))
            }
        }
        XCTAssertGreaterThan(heights[0], 100, "a title, a switch row and its description")
        XCTAssertGreaterThan(heights[1], heights[0], "Hindi at accessibility size wraps instead of clipping")

        let hidden = try XCTUnwrap(render(RecapReminderCard(recapEnabled: false), scheme: .light, language: "en", size: .large))
        XCTAssertLessThan(hidden.size.height, 60, "only the padding while rx_recap is off")
    }
}
