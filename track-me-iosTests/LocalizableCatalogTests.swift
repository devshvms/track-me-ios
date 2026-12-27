import XCTest

/// The string catalogue must never hold the same key twice. A JSON parser keeps the last copy and
/// says nothing, so a clean-looking git merge of two branches that both added a string (as #64 and
/// #66 did with the Live ride card) left two copies, and the build quietly used the later one. This
/// reads the source file itself: the simulator can open the Mac's files.
final class LocalizableCatalogTests: XCTestCase {
    func testNoKeyAppearsTwice() throws {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("track-me-ios/Localizable.xcstrings")
        let text = try String(contentsOf: catalog, encoding: .utf8)
        // Top-level keys sit at four spaces under "strings", one per line: `    "Key" : {`.
        let regex = try NSRegularExpression(pattern: #"^    "((?:[^"\\]|\\.)*)" : \{$"#, options: [.anchorsMatchLines])
        let range = NSRange(text.startIndex..., in: text)
        var seen: [String: Int] = [:]
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, let keyRange = Range(match.range(at: 1), in: text) else { return }
            seen[String(text[keyRange]), default: 0] += 1
        }
        XCTAssertGreaterThan(seen.count, 1_000, "the scan found the catalogue's keys")
        XCTAssertEqual(seen.filter { $0.value > 1 }.keys.sorted(), [], "keys that appear more than once")
    }
}
