import XCTest
@testable import track_me_ios

/// TASK-467/468: the Live ride wire contract, pinned by `Fixtures/live-ride-contract-v1.json`.
/// Android's `LiveRideContractTest` reads the same file, so the two apps build the same bodies and
/// read the same replies. iOS #64 drifted (a plain start and no `liveSessionId` on join), and
/// neither app could join the other's Live ride; this is what stops that from happening again.
final class LiveRideContractTests: XCTestCase {
    func testTokenHashMatchesTheContract() throws {
        let fixture = try loadFixture()
        XCTAssertEqual(try GroupCrypto.groupTokenHash(try string(fixture, "token")), try string(fixture, "tokenHash"))
    }

    func testPairedStartBodyMatchesTheContract() throws {
        let fixture = try loadFixture()
        let start = try object(fixture, "start")
        let input = try object(start, "input")
        let activity = try XCTUnwrap(LiveRideActivity(rawValue: try string(input, "activity")))
        let pair = LiveSharingManager.buildLiveRidePair(
            activity: activity.wireValue,
            tokenHash: try GroupCrypto.groupTokenHash(try string(fixture, "token")),
            joinCode: try string(input, "joinCode"),
            wrappedToken: try string(input, "wrappedToken"),
            meta: try string(input, "meta"),
            roster: try string(input, "roster")
        )
        let body = LiveSharingManager.buildStartRequestBody(
            durationMinutes: try XCTUnwrap(input["durationMinutes"] as? Int),
            username: try string(input, "username"),
            liveRide: pair
        )
        try assertSameJSON(body, try object(start, "body"))
    }

    func testPlainStartHasNoLiveRide() {
        // Flag off stays 1.9.7: a share's start never carries `liveRide`.
        let body = LiveSharingManager.buildStartRequestBody(durationMinutes: 60, username: "Rider A")
        XCTAssertNil(body["liveRide"])
    }

    func testPairedStartReplyNamesTheGroup() throws {
        let fixture = try loadFixture()
        let data = try JSONSerialization.data(withJSONObject: try object(fixture, "startResponse"))
        let parsed = try XCTUnwrap(LiveSharingManager.parseStartResponse(data: data, defaultDurationMinutes: 120))
        let paired = try XCTUnwrap(LiveSharingManager.parsePairedStart(data: data))
        XCTAssertEqual(parsed.sessionId, try string(fixture, "linkSessionId"))
        XCTAssertEqual(paired.groupId, try string(try object(fixture, "resolveResponse"), "groupId"))
        XCTAssertEqual(paired.joinCode, try string(try object(fixture, "start", "input"), "joinCode"))
    }

    func testPlainStartReplyHasNoGroup() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "sessionId": "s", "shareLink": "https://example.test/live/s", "expiresAt": "2027-01-01T02:00:00.000Z",
        ])
        XCTAssertNil(LiveSharingManager.parsePairedStart(data: data))
    }

    func testResolveReadsTheLiveSession() throws {
        let fixture = try loadFixture()
        let paired = try GroupWire.parseResolve(try JSONSerialization.data(withJSONObject: try object(fixture, "resolveResponse")))
        let plain = try GroupWire.parseResolve(try JSONSerialization.data(withJSONObject: try object(fixture, "plainResolveResponse")))
        XCTAssertEqual(paired.liveSessionId, try string(fixture, "linkSessionId"))
        XCTAssertNil(plain.liveSessionId)
    }

    func testJoinChecksTheLinksSession() throws {
        let fixture = try loadFixture()
        let paired = try GroupWire.parseResolve(try JSONSerialization.data(withJSONObject: try object(fixture, "resolveResponse")))
        let plain = try GroupWire.parseResolve(try JSONSerialization.data(withJSONObject: try object(fixture, "plainResolveResponse")))
        let link = try string(fixture, "linkSessionId")

        XCTAssertEqual(try GroupRideManager.liveSessionIdToJoin(resolved: paired, expected: link), link)
        // A token from one Live ride link never joins another session's group.
        XCTAssertThrowsError(try GroupRideManager.liveSessionIdToJoin(resolved: paired, expected: try string(fixture, "otherLinkSessionId"))) {
            XCTAssertEqual($0 as? GroupJoinClientError, .expired)
        }
        // A Live ride link to a plain group is refused, as on Android.
        XCTAssertThrowsError(try GroupRideManager.liveSessionIdToJoin(resolved: plain, expected: link))
        // Community invites have no session: a plain group joins without one.
        XCTAssertNil(try GroupRideManager.liveSessionIdToJoin(resolved: plain, expected: nil))
        // An invite by code alone (no session in the link) joins the paired group with its session.
        XCTAssertEqual(try GroupRideManager.liveSessionIdToJoin(resolved: paired, expected: nil), link)
    }

    func testJoinBodiesMatchTheContract() throws {
        let fixture = try loadFixture()
        let hash = try GroupCrypto.groupTokenHash(try string(fixture, "token"))
        for name in ["join", "plainJoin"] {
            let input = try object(fixture, name, "input")
            let body = GroupRideManager.buildJoinBody(
                groupId: try string(input, "groupId"),
                tokenHash: hash,
                roster: try string(input, "roster"),
                viaCode: try XCTUnwrap(input["viaCode"] as? Bool),
                liveSessionId: input["liveSessionId"] as? String
            )
            try assertSameJSON(body, try object(fixture, name, "body"), name)
        }
    }

    // MARK: - Fixture

    private func loadFixture() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/live-ride-contract-v1.json")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func object(_ root: [String: Any], _ path: String...) throws -> [String: Any] {
        var current = root
        for key in path {
            current = try XCTUnwrap(current[key] as? [String: Any], "missing \(key)")
        }
        return current
    }

    private func string(_ json: [String: Any], _ key: String) throws -> String {
        try XCTUnwrap(json[key] as? String, "missing \(key)")
    }

    /// Compares as the relay reads them: both through JSON, so `Bool` and number types line up.
    private func assertSameJSON(_ actual: [String: Any], _ expected: [String: Any], _ label: String = "",
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let a = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: actual)) as? NSDictionary
        let e = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: expected)) as? NSDictionary
        XCTAssertEqual(a, e, label, file: file, line: line)
    }
}
