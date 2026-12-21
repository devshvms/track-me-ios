import XCTest
@testable import track_me_ios

/// TASK-426: what an upload reply says about viewers is kept for the session that sent it, and
/// only that one. The twin of Android's `uploadRepliesKeepViewerPresenceWithTheirSessionOnly`.
final class LiveSharePresenceWiringTests: XCTestCase {

    private final class SilentLogger: ErrorLogger, @unchecked Sendable {
        func initialize() {}
        func setUserId(_ userId: String?) {}
        func setCustomKey(_ key: String, value: String) {}
        func recordError(_ error: Error) {}
        func log(_ message: String) {}
    }

    private let zeroReply = Data(#"{"ok":true,"activeViewers":0,"presenceKnown":true,"presenceObservedAt":1700000000000}"#.utf8)
    private let unknownReply = Data(#"{"ok":true,"activeViewers":0,"presenceKnown":false}"#.utf8)

    func testAReplyStartsAndClearsTheRunForItsSessionOnly() {
        let manager = LiveSharingManager(errorLogger: SilentLogger())
        manager.sessionId = "sess-presence-1"
        XCTAssertEqual(manager.presenceTrack(for: "sess-presence-1"), PresenceTrack())

        manager.recordUploadReply(zeroReply, for: "sess-presence-1", receivedAt: 5)
        let track = manager.presenceTrack(for: "sess-presence-1")
        XCTAssertEqual(track.latest, PresenceObservation(viewers: 0, observedAtServerMs: 1_700_000_000_000, receivedAt: 5))
        XCTAssertEqual(track.zeroSince, 5)
        XCTAssertEqual(manager.presenceTrack(for: "another-session"), PresenceTrack())
        XCTAssertEqual(manager.presenceTrack(for: nil), PresenceTrack())

        // A reply that could not count forgets the run.
        manager.recordUploadReply(unknownReply, for: "sess-presence-1", receivedAt: 20)
        XCTAssertEqual(manager.presenceTrack(for: "sess-presence-1"), PresenceTrack())
    }

    func testAReplyWithNoBodyForgetsTheRun() {
        let manager = LiveSharingManager(errorLogger: SilentLogger())
        manager.sessionId = "sess-presence-2"
        manager.recordUploadReply(zeroReply, for: "sess-presence-2", receivedAt: 5)
        XCTAssertNotNil(manager.presenceTrack(for: "sess-presence-2").zeroSince)
        manager.recordUploadReply(Data(), for: "sess-presence-2", receivedAt: 20)
        XCTAssertEqual(manager.presenceTrack(for: "sess-presence-2"), PresenceTrack())
    }

    func testAReplyForAnEndedSessionChangesNothing() {
        let manager = LiveSharingManager(errorLogger: SilentLogger())
        manager.sessionId = "sess-new"
        manager.recordUploadReply(zeroReply, for: "sess-old", receivedAt: 5)
        XCTAssertEqual(manager.presenceTrack(for: "sess-new"), PresenceTrack())
        XCTAssertEqual(manager.presenceTrack(for: "sess-old"), PresenceTrack())

        manager.sessionId = nil
        manager.recordUploadReply(zeroReply, for: "sess-new", receivedAt: 6)
        XCTAssertEqual(manager.presenceTrack(for: "sess-new"), PresenceTrack())
    }
}
