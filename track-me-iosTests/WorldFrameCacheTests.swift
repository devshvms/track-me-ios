import UIKit
import XCTest
@testable import track_me_ios

/// TASK-456: the frame cached at the last pause for Home's first paint (SCOPE_1.9.8 §5).
@MainActor
final class WorldFrameCacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("world-frame-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    static func pngDataURL(width: Int = 4, height: Int = 8) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return "data:image/png;base64," + image.pngData()!.base64EncodedString()
    }

    func testReadsPngAndJpegDataURLsOnly() {
        XCTAssertNotNil(WorldFrameCache.imageData(fromDataURL: Self.pngDataURL()))
        XCTAssertNotNil(WorldFrameCache.imageData(fromDataURL: "data:image/jpeg;base64,/9j/4AAQ"))
        XCTAssertNil(WorldFrameCache.imageData(fromDataURL: "data:text/html;base64,PGgxPg=="))
        XCTAssertNil(WorldFrameCache.imageData(fromDataURL: "data:image/png;base64,***"))
        XCTAssertNil(WorldFrameCache.imageData(fromDataURL: "data:image/png;base64,"))
        XCTAssertNil(WorldFrameCache.imageData(fromDataURL: "https://example.com/frame.png"))
    }

    func testRejectsOversizedPayloadsBeforeDecoding() {
        let huge = "data:image/png;base64," + String(repeating: "A", count: WorldFrameCache.maxBytes / 3 * 4 + 8)
        XCTAssertNil(WorldFrameCache.imageData(fromDataURL: huge))
    }

    func testSavesAndLoadsPerLanguage() throws {
        let cache = WorldFrameCache(directory: directory)
        XCTAssertNil(cache.load(lang: "en"), "first launch: nothing cached, the 2.5D image shows")
        XCTAssertTrue(cache.save(dataURL: Self.pngDataURL(), lang: "en"))
        let frame = try XCTUnwrap(cache.load(lang: "en"))
        XCTAssertEqual(frame.size.width * frame.scale, 4)
        XCTAssertNil(cache.load(lang: "de"), "another language's labels never show")
    }

    func testRefusesBytesThatAreNotAnImage() {
        let cache = WorldFrameCache(directory: directory)
        XCTAssertFalse(cache.save(dataURL: "data:image/png;base64," + Data("hello".utf8).base64EncodedString(), lang: "en"))
        XCTAssertNil(cache.load(lang: "en"))
    }

    func testFileNamesStayInsideTheCacheDirectory() {
        let cache = WorldFrameCache(directory: directory)
        XCTAssertEqual(cache.fileURL(lang: "../../etc").lastPathComponent, "last-frame-etc.img")
        XCTAssertEqual(cache.fileURL(lang: "zh-Hans").lastPathComponent, "last-frame-zh-Hans.img")
        XCTAssertEqual(cache.fileURL(lang: "").lastPathComponent, "last-frame-default.img")
        XCTAssertEqual(cache.fileURL(lang: "en").deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
    }
}
