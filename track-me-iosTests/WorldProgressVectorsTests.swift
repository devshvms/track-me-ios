import XCTest
@testable import track_me_ios

/// TASK-457 (inside TASK-456): the World progress model, proved against the shared vectors.
///
/// `world-progress-vectors-v1.json` is a verbatim copy of
/// `.ai/context/home-world-1.9.8/world-data/test-vectors.json`, which Android (TASK-455) must pass
/// too. Read from the repository, like the other vector suites, so the file asserted against is
/// the file a reviewer diffs.
@MainActor
final class WorldProgressVectorsTests: XCTestCase {
    private var vectors: [String: Any]!
    private var catalog: WorldCatalog!

    override func setUpWithError() throws {
        vectors = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: repoFile(
            "track-me-iosTests/Resources/world-progress-vectors-v1.json"))) as? [String: Any])
        catalog = try WorldCatalog.decode(Data(contentsOf: repoFile(
            "track-me-ios/Resources/World/world-checkpoints-v1.json")))
    }

    func testEveryProgressVector() throws {
        let cases = try XCTUnwrap(vectors["progress"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 30)
        for vector in cases {
            let minutes = try XCTUnwrap(vector["minutes"] as? Double)
            let progress = catalog.progress(atMinutes: minutes)
            let at = "at \(minutes) min"
            XCTAssertEqual(progress.checkpointsDone, vector["checkpointsDone"] as? Int, at)
            XCTAssertEqual(progress.of, vector["of"] as? Int, at)
            XCTAssertEqual(progress.lastDone, vector["lastDone"] as? String, at)
            XCTAssertEqual(progress.next, vector["next"] as? String, at)
            XCTAssertEqual(progress.minutesToNext, vector["minutesToNext"] as? Double, at)
            XCTAssertEqual(progress.level, vector["level"] as? Int, at)
            XCTAssertEqual(progress.region, vector["region"] as? String, at)
            XCTAssertEqual(progress.nextCairnAt, vector["nextCairnAt"] as? Double, at)
            XCTAssertEqual(progress.minutesToCairn, vector["minutesToCairn"] as? Double, at)
            XCTAssertEqual(progress.launchReady, vector["launchReady"] as? Bool, at)
        }
    }

    func testEveryCrossingVector() throws {
        let cases = try XCTUnwrap(vectors["crossings"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for vector in cases {
            let from = try XCTUnwrap(vector["from"] as? Double)
            let to = try XCTUnwrap(vector["to"] as? Double)
            XCTAssertEqual(catalog.crossed(from: from, to: to), vector["crossed"] as? [String], "\(from) → \(to)")
        }
    }

    func testLevelThresholdsStayTodays() {
        // SCOPE_1.9.8 §3: level thresholds stay unchanged.
        XCTAssertEqual(catalog.levels.map { Int64($0.minMinutes) }, GamificationEngine.levels.map(\.thresholdMinutes))
    }

    func testBundledCatalogLoadsAndMatchesTheRepositoryCopy() throws {
        XCTAssertEqual(try WorldCatalog.bundled(), catalog)
    }

    func testOutOfRangeMinutesClampToTheStart() {
        XCTAssertEqual(catalog.progress(atMinutes: -30), catalog.progress(atMinutes: 0))
        XCTAssertEqual(catalog.progress(atMinutes: .nan), catalog.progress(atMinutes: 0))
        XCTAssertEqual(catalog.crossed(from: 700, to: 100), [])
        XCTAssertEqual(catalog.crossed(from: .nan, to: 100), [])
    }

    func testCatalogRejectsBrokenData() {
        let unordered = #"{"version":1,"levels":[{"level":1,"minMinutes":0,"region":"coast","nameKey":"a"}],"checkpoints":[{"id":"a","index":0,"minutes":0,"region":"coast"},{"id":"b","index":1,"minutes":0,"region":"coast"}],"launchStation":{"id":"l","unlocksAtMinutes":1},"cairns":{"everyMinutes":60,"onlyOnSegmentsLongerThan":180},"weeklyGoal":{"default":3,"min":1,"max":7}}"#
        XCTAssertThrowsError(try WorldCatalog.decode(Data(unordered.utf8)))
        XCTAssertThrowsError(try WorldCatalog.decode(Data("{}".utf8)))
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
