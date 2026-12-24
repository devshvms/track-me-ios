import XCTest
@testable import track_me_ios

/// TASK-456: the World page ships inside the app (SCOPE_1.9.8 §3/§5: bundled, no network), as merged
/// from Web #19 (TASK-454) into `feat/1.9.8` at `3c3b07e`.
@MainActor
final class WorldBundleTests: XCTestCase {
    private var appBundle: Bundle { Bundle(for: WorldHostController.self) }

    func testWorldPageAndScriptAreBundledSideBySide() throws {
        let page = try XCTUnwrap(WorldAssets.pageURL(in: appBundle), "world.html missing from the app bundle")
        let html = try String(contentsOf: page, encoding: .utf8)
        XCTAssertTrue(html.contains("<script src=\"./world.bundle.js\"></script>"))
        XCTAssertTrue(html.contains("id=\"world-canvas\""))
        let script = page.deletingLastPathComponent().appendingPathComponent("world.bundle.js")
        let size = try XCTUnwrap(try script.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertGreaterThan(size, 100_000)
        XCTAssertLessThan(size, 1_500_000, "§5: the app grows by at most 1.5 MB")
    }

    func testBundledScriptMakesNoNetworkCalls() throws {
        let page = try XCTUnwrap(WorldAssets.pageURL(in: appBundle))
        let js = try String(contentsOf: page.deletingLastPathComponent().appendingPathComponent("world.bundle.js"), encoding: .utf8)
        for call in ["fetch(", "XMLHttpRequest", "WebSocket(", "sendBeacon("] {
            XCTAssertFalse(js.contains(call), "world.bundle.js must stay offline: found \(call)")
        }
        XCTAssertTrue(js.contains("TrackMeWorld"))
        XCTAssertTrue(js.contains("TrackMeHost"))
    }
}
