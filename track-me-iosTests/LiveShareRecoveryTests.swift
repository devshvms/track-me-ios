import XCTest
@testable import track_me_ios

/// TASK-468 item 2 (Product 27 Dec 07:05, as Android #105): the live share survives a kill, and a
/// stop the relay never confirmed is sent again until it is.
@MainActor
final class LiveShareRecoveryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func stored(_ id: String = "sess_1", expiresIn: TimeInterval = 3600) -> PersistedLiveShareSession {
        PersistedLiveShareSession(
            sessionId: id, shareLink: "https://trackme.shvms.in/live/\(id)", expiresAt: now.addingTimeInterval(expiresIn),
            startedAt: now.addingTimeInterval(-600), isRideLinked: true, isLiveSharePrimary: false,
            notifyWatchersOnEnd: true, notifiedWatchersCount: 2, sharedWatcherNames: ["Asha", "Ravi"])
    }

    private func stop(_ id: String = "sess_1", queuedAt: Date? = nil) -> PendingLiveShareStop {
        PendingLiveShareStop(sessionId: id, reason: "Ride ended successfully.", stopKind: "rider_confirmed",
                             notifyWatchersOnEnd: true, distanceKm: 4.2, queuedAt: queuedAt ?? now)
    }

    /// Records each send and answers from a script; nil means no answer.
    private final class Relay {
        var answers: [Int?]
        var sent: [(sessionId: String, refreshed: Bool)] = []
        init(_ answers: [Int?]) { self.answers = answers }
        func send(_ stop: PendingLiveShareStop, _ refresh: Bool) -> Int? {
            sent.append((stop.sessionId, refresh))
            return answers.isEmpty ? nil : answers.removeFirst()
        }
    }

    // MARK: What launch does with the share it was killed with

    func testTheShareResumesOnlyWithItsRide() {
        XCTAssertEqual(LiveShareRecovery.decide(stored: stored(), pendingStopIds: [], rideResumed: true, now: now),
                       .resume(stored()))
        guard case .abandon(let stop) = LiveShareRecovery.decide(stored: stored(), pendingStopIds: [],
                                                                 rideResumed: false, now: now) else {
            return XCTFail("a share whose ride didn't come back is stopped")
        }
        XCTAssertEqual(stop.sessionId, "sess_1")
        XCTAssertEqual(stop.stopKind, "expired", "the rider never confirmed the trip ended")
        XCTAssertFalse(stop.notifyWatchersOnEnd, "so trusted watchers get no ended notice")
    }

    func testAnExpiredShareOrOneAlreadyStoppingIsForgotten() {
        XCTAssertEqual(LiveShareRecovery.decide(stored: stored(expiresIn: 0), pendingStopIds: [], rideResumed: true, now: now),
                       .discard)
        XCTAssertEqual(LiveShareRecovery.decide(stored: stored(), pendingStopIds: ["sess_1"], rideResumed: true, now: now),
                       .discard)
        XCTAssertEqual(LiveShareRecovery.decide(stored: nil, pendingStopIds: [], rideResumed: true, now: now), .nothing)
    }

    // MARK: When a stop counts as done

    func testAStopIsDoneWhenTheRelayConfirmsItOrNoLongerHasTheSession() {
        for code in [200, 204, 404, 410] {
            XCTAssertEqual(LiveShareRecovery.outcome(statusCode: code, alreadyRefreshed: false), .confirmed, "\(code)")
        }
        XCTAssertEqual(LiveShareRecovery.outcome(statusCode: 401, alreadyRefreshed: false), .refreshTokenAndRetry)
        XCTAssertEqual(LiveShareRecovery.outcome(statusCode: 403, alreadyRefreshed: false), .refreshTokenAndRetry)
        XCTAssertEqual(LiveShareRecovery.outcome(statusCode: 401, alreadyRefreshed: true), .retryLater)
        for code: Int? in [nil, 500, 503, 429, 408] {
            XCTAssertEqual(LiveShareRecovery.outcome(statusCode: code, alreadyRefreshed: false), .retryLater, "\(String(describing: code))")
        }
    }

    func testOneStopPerSessionIsKeptAndOldOnesAreDropped() {
        let older = stop("sess_1", queuedAt: now.addingTimeInterval(-60))
        let newer = PendingLiveShareStop(sessionId: "sess_1", reason: "Ride auto-ended.", stopKind: "auto_dwell_ended",
                                         notifyWatchersOnEnd: true, distanceKm: nil, queuedAt: now)
        let stale = stop("sess_0", queuedAt: now.addingTimeInterval(-LiveShareRecovery.pendingStopMaxAge))
        XCTAssertEqual(LiveShareRecovery.pruned([stale, older, stop("sess_2"), newer], now: now), [stop("sess_2"), newer])
        let many = (0..<30).map { stop("s\($0)") }
        XCTAssertEqual(LiveShareRecovery.pruned(many, now: now).map(\.sessionId), (10..<30).map { "s\($0)" })
    }

    // MARK: The store

    func testTheStoreKeepsBothRecordsAndReadsUnreadableDataAsNothing() throws {
        let suite = "LiveShareRecoveryTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsLiveShareSessionStore(defaults: defaults)
        store.saveActive(stored())
        store.upsertPendingStop(stop("sess_0"), now: now)
        let reopened = UserDefaultsLiveShareSessionStore(defaults: defaults)
        XCTAssertEqual(reopened.loadActive(), stored())
        XCTAssertEqual(reopened.loadPendingStops(), [stop("sess_0")])
        reopened.removePendingStop(sessionId: "sess_0")
        XCTAssertNil(defaults.object(forKey: UserDefaultsLiveShareSessionStore.pendingStopsKey))

        defaults.set(Data("not json".utf8), forKey: UserDefaultsLiveShareSessionStore.activeKey)
        defaults.set(Data("[{".utf8), forKey: UserDefaultsLiveShareSessionStore.pendingStopsKey)
        XCTAssertNil(reopened.loadActive())
        XCTAssertEqual(reopened.loadPendingStops(), [])
        XCTAssertNil(defaults.object(forKey: UserDefaultsLiveShareSessionStore.activeKey), "fails closed")
    }

    // MARK: Sending stops

    func testAConfirmedStopIsRemoved() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([200])
        let queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) }, sleep: { _ in })
        queue.enqueue(stop())
        await queue.settle()
        XCTAssertEqual(store.pendingStops, [])
        XCTAssertEqual(relay.sent.map(\.sessionId), ["sess_1"])
    }

    func testAnUnansweredStopIsTriedEvery30SecondsUntilConfirmed() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([nil, nil, 503, nil, nil, nil, nil, 200])
        var waits: [TimeInterval] = []
        let queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) }, sleep: { waits.append($0) })
        queue.enqueue(stop())
        await queue.settle()
        XCTAssertEqual(waits, [2, 4, 8, 15, 30, 30, 30], "as Android #105: no giving up while the app runs")
        XCTAssertEqual(relay.sent.count, 8)
        XCTAssertEqual(store.pendingStops, [])
        XCTAssertFalse(queue.isRunning)
    }

    func testAStopNeverAnsweredIsDroppedOnceADayOld() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([])
        var clock = now
        let queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) },
                                              sleep: { _ in clock = clock.addingTimeInterval(25 * 3600) },
                                              now: { clock })
        queue.enqueue(stop(queuedAt: now))
        await queue.settle()
        XCTAssertEqual(relay.sent.count, 1)
        XCTAssertEqual(store.pendingStops, [], "the loop ends instead of trying for good")
        XCTAssertFalse(queue.isRunning)
    }

    func testAKickWakesTheWaitInsteadOfLettingItRunOut() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([nil, 200])
        let queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) },
                                              sleep: { try? await Task.sleep(nanoseconds: UInt64($0 * 10_000_000_000)) })
        queue.enqueue(stop())
        while relay.sent.isEmpty { await Task.yield() }
        let kickedAt = Date()
        queue.kick()  // what a return to the foreground does
        await queue.settle()
        XCTAssertLessThan(Date().timeIntervalSince(kickedAt), 5, "sent at once, not after the wait (20 s here)")
        XCTAssertEqual(relay.sent.count, 2)
        XCTAssertEqual(store.pendingStops, [])
    }

    func testARejectedTokenIsRefreshedOnce() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([401, 200])
        let queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) }, sleep: { _ in })
        queue.enqueue(stop())
        await queue.settle()
        XCTAssertEqual(relay.sent.map(\.refreshed), [false, true])
        XCTAssertEqual(store.pendingStops, [])
    }

    func testAStopQueuedWhileOthersAreSendingIsSentToo() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([nil, 200, 200])
        var queue: PendingLiveShareStopQueue!
        queue = PendingLiveShareStopQueue(store: store, send: { relay.send($0, $1) }, sleep: { _ in
            if store.pendingStops.count == 1 { queue.enqueue(self.stop("sess_2")) }
        })
        queue.enqueue(stop("sess_1"))
        await queue.settle()
        XCTAssertEqual(store.pendingStops, [])
        XCTAssertEqual(Set(relay.sent.map(\.sessionId)), ["sess_1", "sess_2"])
    }

    // MARK: The manager

    private func manager(_ store: InMemoryLiveShareSessionStore, _ relay: Relay) -> LiveSharingManager {
        LiveSharingManager(errorLogger: SilentLogger(), sessionStore: store,
                           sendStop: { relay.send($0, $1) }, sleep: { _ in })
    }

    func testAfterAKillTheShareComesBackWithItsRide() async {
        let store = InMemoryLiveShareSessionStore()
        store.active = stored()
        let relay = Relay([200])
        let sharing = manager(store, relay)
        sharing.restoreAfterLaunch(rideResumed: true, now: now)
        XCTAssertTrue(sharing.isActive)
        XCTAssertEqual(sharing.sessionId, "sess_1")
        XCTAssertEqual(sharing.shareLink, "https://trackme.shvms.in/live/sess_1")
        XCTAssertEqual(sharing.notifiedWatchersCount, 2)
        XCTAssertEqual(sharing.sharedWatcherNames, ["Asha", "Ravi"])
        XCTAssertTrue(sharing.isRideLinked)
        XCTAssertEqual(sharing.remainingSeconds, 3600)
        XCTAssertEqual(sharing.liveRideSnapshot.sessionId, "sess_1", "the Live ride rebuilds its link from it")

        sharing.notifyWatchersOnEnd = false
        XCTAssertEqual(store.active?.notifyWatchersOnEnd, false, "a change while live is kept too")

        sharing.restoreAfterLaunch(rideResumed: false, now: now)
        XCTAssertTrue(sharing.isActive, "once per launch")

        sharing.stopSession()
        XCTAssertNil(store.active)
        await sharing.stopQueue.settle()
    }

    func testLetFriendsJoinIsKeptWithTheShareAndAnOlderRecordComesBackWatchOnly() async {
        let store = InMemoryLiveShareSessionStore()
        var withChoice = stored()
        withChoice.allowsJoining = true
        store.active = withChoice
        let sharing = manager(store, Relay([200]))
        sharing.restoreAfterLaunch(rideResumed: true, now: now)
        XCTAssertTrue(sharing.allowsJoining)
        XCTAssertTrue(sharing.liveRideSnapshot.allowsJoining)
        sharing.allowsJoining = false
        XCTAssertEqual(store.active?.allowsJoining, false, "a change while live is kept")
        sharing.stopSession()
        await sharing.stopQueue.settle()

        let older = InMemoryLiveShareSessionStore()
        older.active = stored("sess_2")
        XCTAssertNil(older.active?.allowsJoining)
        let relaunched = manager(older, Relay([200]))
        relaunched.restoreAfterLaunch(rideResumed: true, now: now)
        XCTAssertFalse(relaunched.allowsJoining, "unknown choice: watch only (fails closed)")
        relaunched.stopSession()
        await relaunched.stopQueue.settle()

        let encoded = try? JSONEncoder().encode(stored())
        let decoded = encoded.flatMap { try? JSONDecoder().decode(PersistedLiveShareSession.self, from: $0) }
        XCTAssertNotNil(decoded)
        XCTAssertNil(decoded?.allowsJoining, "records saved before this change still read")
    }

    func testAShareWhoseRideDidNotComeBackIsStoppedQuietly() async {
        let store = InMemoryLiveShareSessionStore()
        store.active = stored()
        let relay = Relay([200])
        let sharing = manager(store, relay)
        sharing.restoreAfterLaunch(rideResumed: false, now: now)
        XCTAssertFalse(sharing.isActive)
        XCTAssertNil(store.active)
        await sharing.stopQueue.settle()
        XCTAssertEqual(relay.sent.map(\.sessionId), ["sess_1"])
        XCTAssertEqual(store.pendingStops, [])
    }

    func testStoppingStoresTheStopBeforeForgettingTheSession() async {
        let store = InMemoryLiveShareSessionStore()
        store.active = stored()
        let relay = Relay([nil, 200])
        let sharing = manager(store, relay)
        sharing.restoreAfterLaunch(rideResumed: true, now: now)
        sharing.stopSession(reason: "Ride ended successfully.", distanceKm: 4.2)
        XCTAssertNil(store.active)
        XCTAssertEqual(store.pendingStops.map(\.sessionId), ["sess_1"], "stored at once, before any answer")
        XCTAssertEqual(store.pendingStops.first?.stopKind, "rider_confirmed")
        XCTAssertEqual(store.pendingStops.first?.notifyWatchersOnEnd, true)
        XCTAssertEqual(store.pendingStops.first?.distanceKm, 4.2)
        let leftByAKillNow = store.pendingStops
        await sharing.stopQueue.settle()
        XCTAssertEqual(relay.sent.count, 2, "unanswered, then sent again")
        XCTAssertEqual(store.pendingStops, [])

        // Killed before any answer: the next launch sends it, and the share doesn't come back.
        let afterKill = InMemoryLiveShareSessionStore()
        afterKill.pendingStops = leftByAKillNow
        let relaunched = manager(afterKill, Relay([200]))
        relaunched.restoreAfterLaunch(rideResumed: true, now: now)
        XCTAssertFalse(relaunched.isActive)
        await relaunched.stopQueue.settle()
        XCTAssertEqual(afterKill.pendingStops, [])
    }

    // MARK: The ride ends while its share is still starting (SCOPE 1.9.9 E1)

    func testAShareWhoseRideEndedWhileItWasStartingIsEndedInsteadOfGoingLive() async {
        let store = InMemoryLiveShareSessionStore()
        let relay = Relay([nil, 200])
        let sharing = manager(store, relay)
        let mark = sharing.rideEndMark

        sharing.rideEnded(reason: "Ride ended successfully.")
        XCTAssertEqual(store.pendingStops, [], "there was no session to stop yet")

        XCTAssertTrue(sharing.endIfRideEnded(whileStarting: "sess_late", linkedToRide: true, startMark: mark))
        XCTAssertFalse(sharing.isActive)
        XCTAssertFalse(sharing.isStarting)
        XCTAssertNil(store.active, "so a relaunch can't bring it back")
        XCTAssertEqual(store.pendingStops.map(\.sessionId), ["sess_late"])
        XCTAssertEqual(store.pendingStops.first?.stopKind, "rider_confirmed")
        await sharing.stopQueue.settle()
        XCTAssertEqual(relay.sent.map(\.sessionId), ["sess_late", "sess_late"], "offline first, then confirmed")
        XCTAssertEqual(store.pendingStops, [])
    }

    func testOnlyAShareLinkedToAnEndedRideIsEnded() {
        let store = InMemoryLiveShareSessionStore()
        let sharing = manager(store, Relay([]))
        let mark = sharing.rideEndMark
        XCTAssertFalse(sharing.endIfRideEnded(whileStarting: "sess_1", linkedToRide: true, startMark: mark), "still riding")
        sharing.rideEnded(reason: "Ride ended successfully.")
        XCTAssertFalse(sharing.endIfRideEnded(whileStarting: "sess_1", linkedToRide: false, startMark: mark),
                       "a share with its own time limit goes on")
        XCTAssertFalse(sharing.endIfRideEnded(whileStarting: "sess_2", linkedToRide: true, startMark: sharing.rideEndMark),
                       "the next ride shares as usual")
        XCTAssertEqual(store.pendingStops, [])
    }

    func testAStartSentAgainAfterTheRideEndedIsRefused() {
        let sharing = manager(InMemoryLiveShareSessionStore(), Relay([]))
        let mark = sharing.rideEndMark
        sharing.rideEnded(reason: "Ride ended successfully.")
        var result: Result<String, LiveShareStartError>?
        sharing.startSession(durationMinutes: 240, stopOnRideEnd: true, rideEndMark: mark) { result = $0 }
        XCTAssertEqual(result, .failure(.rideEnded))
        XCTAssertFalse(sharing.isStarting)
        XCTAssertNil(PairedLiveRideBackend.retry(after: .failure(.rideEnded)))
    }

    func testARideEndStopsTheShareLinkedToItAndLeavesOneWithItsOwnTimeLimit() async {
        for linked in [true, false] {
            let store = InMemoryLiveShareSessionStore()
            var active = stored()
            active.isRideLinked = linked
            store.active = active
            let relay = Relay([200])
            let sharing = manager(store, relay)
            sharing.restoreAfterLaunch(rideResumed: true, now: now)
            sharing.rideEnded(reason: "Ride auto-ended.", stopKind: .autoDwellEnded, distanceKm: 4.2)
            await sharing.stopQueue.settle()
            XCTAssertEqual(relay.sent.map(\.sessionId), linked ? ["sess_1"] : [])
            XCTAssertEqual(store.active == nil, linked)
        }
    }

    func testStoppingTheShareEndsTheGroupHostedWithItButAnExpiryLeavesThatToTheRelay() async {
        var ended: [String] = []
        func sharing(_ store: InMemoryLiveShareSessionStore) -> LiveSharingManager {
            LiveSharingManager(errorLogger: SilentLogger(), sessionStore: store, sendStop: { _, _ in 200 },
                               sleep: { _ in }, pairedShareStopped: { ended.append($0) })
        }
        let store = InMemoryLiveShareSessionStore()
        store.active = stored()
        let rideEnded = sharing(store)
        rideEnded.restoreAfterLaunch(rideResumed: true, now: now)
        rideEnded.stopSession(reason: "Ride ended successfully.")
        XCTAssertEqual(ended, ["sess_1"], "at once, before the relay answers (offline too)")
        await rideEnded.stopQueue.settle()

        let expiring = InMemoryLiveShareSessionStore()
        expiring.active = stored("sess_2")
        let timedOut = sharing(expiring)
        timedOut.restoreAfterLaunch(rideResumed: true, now: now)
        timedOut.stopSession(reason: "Share window elapsed.", stopKind: .expired)
        XCTAssertEqual(ended, ["sess_1"], "the group expires with it on the relay, which tells riders")
        await timedOut.stopQueue.settle()
    }
}

private final class SilentLogger: ErrorLogger, @unchecked Sendable {
    func initialize() {}
    func setUserId(_ userId: String?) {}
    func setCustomKey(_ key: String, value: String) {}
    func recordError(_ error: Error) {}
    func log(_ message: String) {}
}
