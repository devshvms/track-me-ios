import XCTest
@testable import track_me_ios

/// shvm's ride, 29 Dec: the viewer showed "Live now" and "Signal paused" under "This live sharing
/// session has ended or expired", with the duration still counting. One state decides it all now.
final class LiveViewerEndedStateTests: XCTestCase {
    private let started = "2026-12-29T00:55:30Z"
    private let lastUpdate = "2026-12-29T01:55:00Z"
    private let afterLimit = ISO8601DateFormatter().date(from: "2026-12-29T02:30:00Z")!
    private let limitLine = "Sharing time limit reached. The ride may still be going."

    private func snapshot(_ json: String) -> LiveSessionSnapshot {
        LiveSessionViewerRepository.parseSnapshot(sessionId: "s1", data: Data(json.utf8))!
    }

    private func active(paused: Bool = false, timestamp: String? = nil) -> LiveSessionSnapshot {
        let stamp = timestamp.map { ", \"timestamp\": \"\($0)\"" } ?? ""
        return snapshot("""
        {"username": "R", "status": "active", "startedAt": "\(started)", "isPaused": \(paused),
         "lastLocation": {"lat": 12.97, "lng": 77.59, "speed": 28, "batteryLevel": 75, "isPaused": \(paused)\(stamp)},
         "path": [[12.96, 77.58], [12.97, 77.59]]}
        """)
    }

    private func ended(stopKind: String, stopReason: String?) -> LiveSessionSnapshot {
        let reason = stopReason.map { ", \"stopReason\": \"\($0)\"" } ?? ""
        return snapshot("""
        {"username": "R", "status": "stopped", "startedAt": "\(started)", "endedAt": "2026-12-29T01:55:30.000Z",
         "stopKind": "\(stopKind)"\(reason),
         "lastLocation": {"lat": 12.97, "lng": 77.59, "timestamp": "\(lastUpdate)"},
         "path": [[12.96, 77.58], [12.97, 77.59]]}
        """)
    }

    func testA404AfterAnActiveSnapshotIsEndedAtTheLastUpdate() throws {
        let before = active(timestamp: lastUpdate)
        XCTAssertTrue(before.isStaleSignal(now: afterLimit))

        let after = try XCTUnwrap(LiveSessionViewerRepository.endedWhenMissing(before, now: afterLimit))

        XCTAssertFalse(after.isActive, "no Live now")
        XCTAssertFalse(after.isStaleSignal(now: afterLimit), "no Signal paused")
        XCTAssertFalse(after.isRiderPaused)
        XCTAssertEqual(after.endedAt, lastUpdate)
        XCTAssertEqual(after.formatDuration(now: afterLimit), after.formatDuration(now: afterLimit.addingTimeInterval(3600)), "duration frozen")
        XCTAssertEqual(after.path, before.path)
        XCTAssertEqual(after.lastLocation, before.lastLocation)
        XCTAssertEqual(
            LiveSessionViewerRepository.endedNotice(snapshot: after, isExpiredOrMissing: true),
            LocalizationHelper.localized("This live sharing session has ended or expired.")
        )
    }

    func testAPausedRiderWhoseShareWentMissingReadsEndedNotPaused() throws {
        let after = try XCTUnwrap(LiveSessionViewerRepository.endedWhenMissing(active(paused: true, timestamp: lastUpdate), now: afterLimit))
        XCTAssertFalse(after.isRiderPaused)
        XCTAssertNil(after.effectivePauseReason)
        XCTAssertFalse(after.isActive)
    }

    func testAShareWithNoUpdateYetFreezesWhenItWentMissing() throws {
        let after = try XCTUnwrap(LiveSessionViewerRepository.endedWhenMissing(active(), now: afterLimit))
        XCTAssertEqual(after.endedAt, ISO8601DateFormatter().string(from: afterLimit))
        XCTAssertEqual(after.formatDuration(now: afterLimit), after.formatDuration(now: afterLimit.addingTimeInterval(600)))
    }

    func testAShareThatAlreadyEndedKeepsItsOwnStop() {
        let stopped = ended(stopKind: "rider_confirmed", stopReason: "Arrived")
        XCTAssertEqual(LiveSessionViewerRepository.endedWhenMissing(stopped, now: afterLimit), stopped)
        XCTAssertNil(LiveSessionViewerRepository.endedWhenMissing(nil, now: afterLimit))
    }

    func testA404BeforeAnySnapshotShowsTheExpiredNotice() {
        XCTAssertEqual(
            LiveSessionViewerRepository.endedNotice(snapshot: nil, isExpiredOrMissing: true),
            LocalizationHelper.localized("This live sharing session has ended or expired.")
        )
    }

    func testATimeLimitStopReadsTheLocalizedLineNotTheServersEnglish() {
        let expired = ended(stopKind: "expired", stopReason: limitLine)
        XCTAssertTrue(expired.isTimeLimitReached)
        XCTAssertEqual(LiveSessionViewerRepository.endedNotice(snapshot: expired, isExpiredOrMissing: false), LocalizationHelper.localized(limitLine))
        // Shipped phones send their own English reason with an early expired stop.
        let legacy = ended(stopKind: "expired", stopReason: "Max ride duration reached, stopping.")
        XCTAssertEqual(LiveSessionViewerRepository.endedNotice(snapshot: legacy, isExpiredOrMissing: false), LocalizationHelper.localized(limitLine))
    }

    func testAManualStopStillShowsTheRidersReason() {
        let stopped = ended(stopKind: "rider_confirmed", stopReason: "Arrived home")
        XCTAssertFalse(stopped.isTimeLimitReached)
        XCTAssertEqual(LiveSessionViewerRepository.endedNotice(snapshot: stopped, isExpiredOrMissing: false), "Arrived home")
        let noReason = ended(stopKind: "rider_confirmed", stopReason: nil)
        XCTAssertEqual(
            LiveSessionViewerRepository.endedNotice(snapshot: noReason, isExpiredOrMissing: false),
            LocalizationHelper.localized("The rider has ended this live trip.")
        )
    }

    func testARiderOfflineInsideTheLimitIsStillLiveWithSignalPaused() {
        // Only a 404 or a stopped answer ends the viewer; a stale active share stays active.
        let offline = active(timestamp: lastUpdate)
        XCTAssertTrue(offline.isActive)
        XCTAssertTrue(offline.isStaleSignal(now: afterLimit))
        XCTAssertFalse(offline.isTimeLimitReached)
        let back = active(timestamp: ISO8601DateFormatter().string(from: afterLimit.addingTimeInterval(-5)))
        XCTAssertFalse(back.isStaleSignal(now: afterLimit))
    }

    func testTheTimeLimitLineIsTranslatedInEveryLanguage() {
        let expected = [
            "de": "Das Zeitlimit für die Freigabe ist erreicht. Die Fahrt läuft möglicherweise noch.",
            "en": limitLine,
            "es": "Se alcanzó el límite de tiempo para compartir. Puede que la ruta siga en curso.",
            "fr": "La durée de partage est écoulée. La sortie est peut-être encore en cours.",
            "hi": "शेयर करने की समय सीमा पूरी हो गई। राइड अभी भी चल रही हो सकती है।",
            "ja": "共有の制限時間に達しました。ライドはまだ続いている可能性があります。",
            "zh-Hans": "共享时间已到。骑行可能仍在继续。",
        ]
        for (code, line) in expected {
            XCTAssertEqual(LocalizationHelper.localized(limitLine, localeCode: code), line, code)
        }
    }

    func testTheSpokenSummaryOfATimeLimitSaysSharingEndedNotTheTrip() {
        let line = LocalizationHelper.localized(limitLine)
        let spoken = LiveSessionViewerRepository.formatConcludedSummary(
            stopReason: line, totalDistanceMeters: 1900, durationSeconds: 3600, sharingEnded: true
        ).a11yText
        XCTAssertTrue(spoken.hasPrefix("Live sharing ended. \(line)"), spoken)
        XCTAssertFalse(spoken.contains("Trip ended"), spoken)
        let manual = LiveSessionViewerRepository.formatConcludedSummary(
            stopReason: "Arrived home", totalDistanceMeters: 1900, durationSeconds: 3600
        ).a11yText
        XCTAssertTrue(manual.hasPrefix("Trip ended. Arrived home"), manual)
    }

    func testStopKindIsParsedAndAbsentOnOlderServers() {
        XCTAssertEqual(ended(stopKind: "EXPIRED", stopReason: "x").stopKind, "expired")
        XCTAssertNil(active().stopKind)
        XCTAssertFalse(active().isTimeLimitReached)
    }
}
