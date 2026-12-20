import XCTest
@testable import track_me_ios

/// TASK-422: the same file drives Android's `AchievementVectorsTest`. Change both copies together.
final class AchievementVectorsTests: XCTestCase {

    private func vectors() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/achievements-v1.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testLedgerMatchesSharedVectors() throws {
        let cases = try XCTUnwrap(vectors()["ledger"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let name = item["description"] as! String
            let rides = (item["rides"] as! [[String: Any]]).map(ride)
            let byKey = Dictionary(uniqueKeysWithValues: rides.map { ($0.rideKey, $0) })
            let book = AchievementLedger.derive(rides)

            var expected: [String: [EarnedAchievement]] = [:]
            for (key, awards) in item["earned"] as! [String: [[String: Any]]] {
                expected[key] = awards.map {
                    EarnedAchievement(
                        type: AchievementType(rawValue: $0["type"] as! String)!,
                        persona: byKey[key]!.persona,
                        value: $0["value"] as! Double,
                        previousBest: $0["previous_best"] as? Double,
                        earnedAtEpochMillis: byKey[key]!.startedAtEpochMillis,
                        isCurrentRecord: $0["is_current_record"] as! Bool
                    )
                }
            }
            XCTAssertEqual(book.earnedByRide, expected, name)

            let holders = (item["holders"] as! [[String: Any]]).map {
                AchievementHolder(
                    type: AchievementType(rawValue: $0["type"] as! String)!,
                    persona: RidePersona(rawValue: $0["persona"] as! String)!,
                    rideKey: $0["ride_key"] as! String,
                    value: $0["value"] as! Double,
                    achievedAtEpochMillis: byKey[$0["ride_key"] as! String]!.startedAtEpochMillis
                )
            }
            XCTAssertEqual(book.currentHolders, holders, name)
        }
    }

    func testFastestEffortsMatchSharedVectors() throws {
        let cases = try XCTUnwrap(vectors()["efforts"] as? [[String: Any]])
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let samples = (item["samples"] as! [[Any]]).map {
                EffortSample(
                    timestampMillis: ($0[0] as! NSNumber).int64Value,
                    cumulativeDistanceMeters: $0[1] as? Double,
                    isPauseBoundary: $0[2] as! Bool
                )
            }
            XCTAssertEqual(
                FastestEffort.fastestMillis(
                    samples,
                    targetMeters: item["target_meters"] as! Double,
                    persona: RidePersona(rawValue: item["persona"] as! String)!
                ),
                (item["expected_millis"] as? NSNumber)?.int64Value,
                item["description"] as! String
            )
        }
    }

    func testCodecRoundTripsAndLeavesOtherVersionsAlone() throws {
        let codec = try XCTUnwrap(vectors()["codec"] as? [String: [String: Any]])
        let canonical = try XCTUnwrap(codec["canonical"])
        let awards = AchievementCodec.decode(text(canonical))
        XCTAssertEqual(awards, [
            EarnedAchievement(type: .first5K, persona: .walk, value: 5200.5, earnedAtEpochMillis: 1_766_200_000_000),
            EarnedAchievement(type: .longestDistance, persona: .walk, value: 5200.5, previousBest: 4100.25,
                              earnedAtEpochMillis: 1_766_200_000_000, isCurrentRecord: true),
        ])
        assertSameJSON(AchievementCodec.encode(awards), canonical)

        // Unknown types and fields survive an edit by this build.
        let newerBuild = try XCTUnwrap(codec["from_a_newer_build"])
        let known = AchievementCodec.decode(text(newerBuild))
        XCTAssertEqual(known.map(\.type), [.longestDistance])
        assertSameJSON(AchievementCodec.encode(known, existingJson: text(newerBuild)), newerBuild)

        // A newer schema is neither shown nor overwritten.
        let newerSchema = text(try XCTUnwrap(codec["newer_schema"]))
        XCTAssertEqual(AchievementCodec.decode(newerSchema), [])
        XCTAssertEqual(AchievementCodec.encode(awards, existingJson: newerSchema), newerSchema)
    }

    private func ride(_ json: [String: Any]) -> AchievementRide {
        AchievementRide(
            rideKey: json["ride_key"] as! String,
            startedAtEpochMillis: (json["started_at"] as! NSNumber).int64Value,
            persona: RidePersona(rawValue: json["persona"] as! String)!,
            source: json["source"] as! String,
            distanceMeters: json["distance_meters"] as! Double,
            movingMillis: (json["moving_millis"] as? NSNumber)?.int64Value,
            qualifiesForStats: json["qualifies_for_stats"] as? Bool ?? true,
            isSample: json["is_sample"] as? Bool ?? false,
            pendingDelete: json["pending_delete"] as? Bool ?? false,
            fastest1KMillis: (json["fastest_1k_millis"] as? NSNumber)?.int64Value,
            fastest5KMillis: (json["fastest_5k_millis"] as? NSNumber)?.int64Value
        )
    }

    private func text(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func assertSameJSON(_ actual: String?, _ expected: [String: Any], line: UInt = #line) {
        let parsed = actual.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary }
        XCTAssertEqual(parsed, expected as NSDictionary, line: line)
    }
}
