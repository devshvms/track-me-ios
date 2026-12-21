import XCTest
@testable import track_me_ios

/// TASK-426: the client side of the presence contract and the idle cadence it allows.
final class LivePresenceTests: XCTestCase {

    private func reply(_ viewers: String, known: String = "true", at: String = "1700000000000") -> Data {
        Data(#"{"ok":true,"activeViewers":\#(viewers),"presenceKnown":\#(known),"presenceObservedAt":\#(at)}"#.utf8)
    }

    private func zero(_ atServer: Int64, _ received: TimeInterval) -> PresenceObservation {
        PresenceObservation(viewers: 0, observedAtServerMs: atServer, receivedAt: received)
    }

    func testParseAcceptsOnlyAConfirmedCount() {
        XCTAssertEqual(LivePresence.parse(data: reply("3"), receivedAt: 42),
                       PresenceObservation(viewers: 3, observedAtServerMs: 1_700_000_000_000, receivedAt: 42))
        XCTAssertEqual(LivePresence.parse(data: reply("0"), receivedAt: 0)?.viewers, 0)
        XCTAssertEqual(LivePresence.parse(data: reply("2.0"), receivedAt: 0)?.viewers, 2)
        // An older server: the numeric count alone confirms nothing.
        XCTAssertNil(LivePresence.parse(data: Data(#"{"ok":true,"activeViewers":0}"#.utf8), receivedAt: 0))
        // The server could not count: activeViewers reads 0 but is not a zero.
        XCTAssertNil(LivePresence.parse(data: Data(#"{"ok":true,"activeViewers":0,"presenceKnown":false}"#.utf8), receivedAt: 0))
        let bad: [Data] = [
            reply("0", known: #""true""#), reply("0", known: "1"), reply("0", known: "null"),
            reply("-1"), reply("1.5"), reply(#""3""#), reply("true"), reply("null"),
            reply("0", at: "null"), reply("0", at: "0"), reply("0", at: "-5"), reply("0", at: #""x""#),
            Data(), Data("not json".utf8), Data("[]".utf8),
        ]
        for body in bad {
            XCTAssertNil(LivePresence.parse(data: body, receivedAt: 0), String(decoding: body, as: UTF8.self))
        }
    }

    func testIdleNeedsTheSwitchAFreshZeroAndTheGracePeriod() {
        var track = PresenceTrack().after(zero(1_000, 0))
        XCTAssertFalse(LivePresence.isIdle(enabled: true, track: track, now: 0))
        // Zeros keep arriving every 15 s; uploads slow only once they have held for the grace period.
        var t: TimeInterval = 0
        while t < LivePresence.idleGrace {
            t += 15
            track = track.after(zero(1_000 + Int64(t * 1000), t))
            XCTAssertEqual(LivePresence.isIdle(enabled: true, track: track, now: t), t >= LivePresence.idleGrace, "at \(t) s")
        }
        XCTAssertEqual(track.zeroSince, 0)
        XCTAssertFalse(LivePresence.isIdle(enabled: false, track: track, now: t), "switch off is the shipped cadence")
        // The newest zero goes stale when uploads stop getting through.
        XCTAssertTrue(LivePresence.isIdle(enabled: true, track: track, now: t + LivePresence.staleAfter))
        XCTAssertFalse(LivePresence.isIdle(enabled: true, track: track, now: t + LivePresence.staleAfter + 0.001))
        XCTAssertFalse(LivePresence.isIdle(enabled: true, track: PresenceTrack(), now: t), "nothing known")
    }

    func testAViewerAnUnknownReplyOrAGapEndsTheRun() {
        let grace = LivePresence.idleGrace, stale = LivePresence.staleAfter
        let idle = PresenceTrack(latest: zero(1_000, grace), zeroSince: 0)
        XCTAssertTrue(LivePresence.isIdle(enabled: true, track: idle, now: grace))

        let watched = idle.after(PresenceObservation(viewers: 1, observedAtServerMs: 2_000, receivedAt: grace + 1))
        XCTAssertNil(watched.zeroSince)
        XCTAssertFalse(LivePresence.isIdle(enabled: true, track: watched, now: grace + 1))

        XCTAssertEqual(idle.after(nil), PresenceTrack())

        let afterGap = idle.after(zero(2_000, grace + stale + 1))
        XCTAssertEqual(afterGap.zeroSince, grace + stale + 1)
        XCTAssertFalse(LivePresence.isIdle(enabled: true, track: afterGap, now: grace + stale + 1))

        // After a viewer leaves, the grace period starts again from the first zero.
        XCTAssertEqual(watched.after(zero(3_000, grace + 5)).zeroSince, grace + 5)
    }

    func testALateReplyCannotReplaceANewerOne() {
        let newer = PresenceTrack(latest: PresenceObservation(viewers: 2, observedAtServerMs: 5_000, receivedAt: 100))
        XCTAssertEqual(newer.after(zero(4_999, 101)), newer)
    }

    func testIdleSlowsToAMinuteButKeepsASlowerRiderSetting() {
        XCTAssertEqual(LivePresence.interval(shipped: 15, idle: false), 15)
        XCTAssertEqual(LivePresence.interval(shipped: 15, idle: true), LivePresence.idleInterval)
        XCTAssertEqual(LivePresence.interval(shipped: 30, idle: true), LivePresence.idleInterval)
        XCTAssertEqual(LivePresence.interval(shipped: 120, idle: true), 120)
    }

    func testTheClockMovesForward() {
        let a = LivePresence.now()
        let b = LivePresence.now()
        XCTAssertGreaterThan(a, 0)
        XCTAssertGreaterThanOrEqual(b, a)
    }
}
