import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): starting, joining, stopping and the relays ending a Live ride (SCOPE_1.9.8
/// §14), against a fake backend and fake relays, as Android's `LiveRideManagerTest` (#88) does.
@MainActor
final class LiveRideManagerTests: XCTestCase {
    private final class FakeBackend: LiveRideBackend {
        var tracksLocalRelays = true
        var startResult: Result<LiveRideStarted, Error> = .success(LiveRideStarted(
            sessionId: "sess_1", groupId: "grp_1", shareLink: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv",
            joinCode: "ABCD2345", expiresAtMillis: 2_000_000, notifiedWatchersCount: 2, sharedWatcherNames: ["Sam"]))
        var joinResult: Result<LiveRideJoined, Error> = .success(LiveRideJoined(
            sessionId: "sess_1", groupId: "grp_1", shareLink: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv",
            joinCode: "ABCD2345", expiresAtMillis: 2_000_000))
        var calls: [String] = []
        var onStart: (() -> Void)?
        /// What the real relays do before a start or a join returns.
        var relaysStarted: (() -> Void)?
        var relaysJoined: (() -> Void)?

        func startHostSession(_ request: LiveRideHostRequest) async throws -> LiveRideStarted {
            calls.append("start \(request.activity.rawValue) \(request.durationMinutes)")
            onStart?()
            let started = try startResult.get()
            relaysStarted?()
            return started
        }
        func joinSession(_ invite: LiveRideDeepLink) async throws -> LiveRideJoined {
            calls.append("join \(invite.inviteToken ?? invite.joinCode ?? "-")")
            let joined = try joinResult.get()
            relaysJoined?()
            return joined
        }
        func stopHostSession(reason: String, stopKind: LiveShareStopKind) async { calls.append("stop \(stopKind.rawValue)") }
        func leaveJoinedSession() async { calls.append("leave") }
    }

    private struct Failure: Error {}

    private let backend = FakeBackend()
    private var share = LiveShareSnapshot()
    private var group = GroupSessionState()
    private var notice: GroupEndNotice?
    private var events: [LiveRideTelemetryEvent] = []
    private let now: Int64 = 1_000_000

    private func makeManager() -> LiveRideManager {
        // As the coupled backend leaves them: the live share active and the group preparing for
        // the host; the group live for a rider.
        backend.relaysStarted = { [unowned self] in
            share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 0)
            group = liveGroup(riders: 1, leader: true)
            group.status = .preparing
        }
        backend.relaysJoined = { [unowned self] in
            if !group.isActive { group = liveGroup(riders: 2, leader: false) }
        }
        return LiveRideManager(backend: backend, relays: { [unowned self] in (share, group, notice) },
                        nowMillis: { [now] in now }, report: { [unowned self] in events.append($0) })
    }

    private func liveGroup(riders: Int, leader: Bool) -> GroupSessionState {
        var g = GroupSessionState()
        g.status = .live
        g.groupId = "grp_1"
        g.isLeader = leader
        g.expiresAtMillis = 2_000_000
        g.roster = (0..<riders).map { GroupWire.RosterEntry(uid: "u\($0)", displayName: nil, initials: nil, photoUrl: nil) }
        return g
    }

    private func names() -> [String] { events.map(\.name) }

    // MARK: Start

    func testStartingAsHostReturnsTheStartedStateAndReportsTheSource() async throws {
        let manager = makeManager()
        let started = try await manager.startAsHost(LiveRideHostRequest(activity: .walk, durationMinutes: 60), source: .startSheet).get()
        XCTAssertEqual(backend.calls, ["start walk 60"])
        XCTAssertEqual(started.status, .active)
        XCTAssertEqual(started.role, .host)
        XCTAssertEqual(started.activity, .walk)
        XCTAssertEqual(started.shareLink, "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv")
        XCTAssertEqual(started.notifiedWatchersCount, 2)
        XCTAssertEqual(names(), ["live_ride_started"])
        XCTAssertEqual(events.first?.properties["source"], "start_sheet")
    }

    func testLetFriendsJoinOffHandsOutTheWatchOnlyLinkAndTheNextRideStartsWithItOn() async throws {
        let manager = makeManager()
        _ = try await manager.startAsHost(LiveRideHostRequest(activity: .walk, durationMinutes: 60), source: .startSheet).get()
        XCTAssertEqual(manager.linkToShare, "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv")
        manager.allowsJoining = false
        XCTAssertEqual(manager.linkToShare, "https://trackme.shvms.in/live/sess_1", "no join token: watch only")
        await manager.stopOrLeave()
        XCTAssertTrue(manager.allowsJoining, "on by default for each new ride")
    }

    func testLetFriendsJoinTurnedOffBeforeTheStartCarriesIntoTheRide() async throws {
        // As on Android: the setup screen's switch decides the first link handed out.
        let manager = makeManager()
        manager.allowsJoining = false
        let started = try await manager.startAsHost(LiveRideHostRequest(activity: .walk, durationMinutes: 60), source: .startSheet).get()
        XCTAssertFalse(manager.allowsJoining)
        XCTAssertEqual(manager.linkToShare, "https://trackme.shvms.in/live/sess_1")
        XCTAssertEqual(manager.linkToShare(for: started), "https://trackme.shvms.in/live/sess_1",
                       "the link copied and shared right after the start has no join token either")
    }

    func testTheWatchOnlyLinkDropsTheTokenAndALegacyInviteHasNone() {
        XCTAssertEqual(LiveRideLink.watchOnlyURL(from: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"),
                       "https://trackme.shvms.in/live/sess_1")
        XCTAssertEqual(LiveRideLink.watchOnlyURL(from: "https://trackme.shvms.in/live/sess_1"), "https://trackme.shvms.in/live/sess_1")
        XCTAssertNil(LiveRideLink.watchOnlyURL(from: "https://trackme.shvms.in/g/#AbCdEfGhIjKlMnOpQrStUv"))
        XCTAssertNil(LiveRideLink.watchOnlyURL(from: "https://trackme.shvms.in/live/"))
        XCTAssertEqual(LiveRideLink.displayText(for: "https://trackme.shvms.in/live/8f3k2q#AbCdEfGhIjKlMnOpQrStUv"),
                       "trackme.shvms.in/live/8f3k2q", "no scheme, no token on screen")
    }

    func testStateShowsStartingWhileTheBackendWorks() async {
        let manager = makeManager()
        var during: LiveRideState?
        backend.onStart = { during = manager.state }
        await manager.startAsHost(LiveRideHostRequest(activity: .car, durationMinutes: 30), source: .rideScreen)
        XCTAssertEqual(during?.status, .starting)
        XCTAssertEqual(during?.activity, .car)
    }

    func testAFailedStartShowsAnErrorAndReportsNothing() async {
        backend.startResult = .failure(Failure())
        let manager = makeManager()
        let result = await manager.startAsHost(LiveRideHostRequest(activity: .run, durationMinutes: 30), source: .homeCard)
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(manager.state.status, .error)
        XCTAssertEqual(names(), [])
    }

    func testARideEndedBeforeItWasSharedIsNotAnError() async {
        backend.startResult = .failure(LiveShareStartError.rideEnded)
        let manager = makeManager()
        let result = await manager.startAsHost(LiveRideHostRequest(activity: .cycle, durationMinutes: 240), source: .startSheet)
        XCTAssertThrowsError(try result.get())
        XCTAssertEqual(manager.state, LiveRideState())
        XCTAssertEqual(names(), [])
    }

    // MARK: Relays

    func testTheHostsCountsFollowTheRelays() async {
        let manager = makeManager()
        await manager.startAsHost(LiveRideHostRequest(activity: .cycle, durationMinutes: 60), source: .startSheet)
        share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 3)
        group = liveGroup(riders: 2, leader: true)
        manager.relaysChanged()
        XCTAssertEqual(manager.state.ridersCount, 2)
        XCTAssertEqual(manager.state.watchersCount, 3)
    }

    func testRelaysEndingTheSessionResetItAndReportOneLeaveWithTheReason() async {
        let manager = makeManager()
        await manager.startAsHost(LiveRideHostRequest(activity: .walk, durationMinutes: 60), source: .startSheet)
        share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 1)
        manager.relaysChanged()
        share = LiveShareSnapshot(isActive: false, isExpired: true, sessionId: nil)
        manager.relaysChanged()
        manager.relaysChanged()
        XCTAssertEqual(manager.state, LiveRideState())
        XCTAssertEqual(names(), ["live_ride_started", "live_ride_left"], "one leave, however often the relays report")
        XCTAssertEqual(events.last?.properties["reason"], "expired")
    }

    func testAJoinedRiderLeavesWithHostEndedWhenTheGroupEnds() async {
        group = liveGroup(riders: 2, leader: false)
        let manager = makeManager()
        let joined = await manager.join(LiveRideDeepLink(sessionId: "sess_1", inviteToken: "AbCdEfGhIjKlMnOpQrStUv"), activity: .run)
        XCTAssertEqual(try joined.get().ridersCount, 2)
        XCTAssertEqual(backend.calls, ["join AbCdEfGhIjKlMnOpQrStUv"])
        group.status = .ended
        notice = GroupEndNotice(reason: .ended, rideStillRecording: true)
        manager.relaysChanged()
        XCTAssertEqual(manager.state.status, .idle)
        XCTAssertEqual(names(), ["live_ride_joined", "live_ride_left"])
        XCTAssertEqual(events.last?.properties["reason"], "host_ended")
        XCTAssertEqual(events.first?.properties["activity"], "run")
    }

    // MARK: Stop

    func testStoppingAsHostStopsBothRelaysAndReportsOneLeave() async {
        let manager = makeManager()
        await manager.startAsHost(LiveRideHostRequest(activity: .walk, durationMinutes: 60), source: .startSheet)
        share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 2)
        group = liveGroup(riders: 1, leader: true)
        manager.relaysChanged()

        await manager.stopOrLeave()
        // The relays wind down after the backend stopped them.
        share = LiveShareSnapshot(isActive: false, sessionId: nil)
        group = GroupSessionState()
        manager.relaysChanged()

        XCTAssertEqual(backend.calls, ["start walk 60", "stop rider_confirmed"])
        XCTAssertEqual(manager.state, LiveRideState())
        XCTAssertEqual(names(), ["live_ride_started", "live_ride_left"])
        XCTAssertEqual(events.last?.properties["reason"], "rider_stopped")
        XCTAssertEqual(events.last?.properties["watchers_bucket"], "2_3")
    }

    func testARiderStoppingLeavesWithoutEndingTheRide() async {
        group = liveGroup(riders: 3, leader: false)
        let manager = makeManager()
        await manager.join(LiveRideDeepLink(sessionId: nil, inviteToken: nil, joinCode: "ABCD2345", isLegacyGroupLink: true), activity: .cycle)
        await manager.stopOrLeave()
        XCTAssertEqual(backend.calls, ["join ABCD2345", "leave"])
    }

    @MainActor @Observable
    final class ObservableRelays {
        var share = LiveShareSnapshot()
        var group = GroupSessionState()
    }

    func testObservingTheRelaysFollowsThemWithoutBeingAsked() async throws {
        let source = ObservableRelays()
        let manager = LiveRideManager(backend: backend, relays: { (source.share, source.group, nil) },
                                      nowMillis: { [now] in now }, report: { [unowned self] in events.append($0) })
        manager.startObservingRelays()
        source.group = liveGroup(riders: 3, leader: false)
        try await waitFor { manager.state.ridersCount == 3 }
        XCTAssertEqual(manager.state.role, .joinedRider, "a group still live after a relaunch")
        source.group.roster.removeLast()
        try await waitFor { manager.state.ridersCount == 2 }
        source.group = GroupSessionState()
        try await waitFor { manager.state == LiveRideState() }
    }

    private func waitFor(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    func testStoppingWithNothingRunningDoesNothing() async {
        let manager = makeManager()
        await manager.stopOrLeave()
        XCTAssertEqual(backend.calls, [])
        XCTAssertEqual(names(), [])
    }

    // MARK: "Let friends join" after a relaunch (Codex, #78)

    private let token = "AbCdEfGhIjKlMnOpQrStUv"

    private func restoredHostRelays(allowsJoining: Bool) {
        share = LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 1, allowsJoining: allowsJoining)
        group = liveGroup(riders: 1, leader: true)
        group.inviteToken = token
    }

    func testAHostWhoTurnedJoiningOffStillSharesWatchOnlyAfterARelaunch() throws {
        restoredHostRelays(allowsJoining: false)
        let manager = makeManager()
        XCTAssertEqual(manager.state.role, .host)
        XCTAssertFalse(manager.allowsJoining, "the opt-out survives the kill")
        let link = try XCTUnwrap(manager.linkToShare)
        XCTAssertEqual(link, "https://trackme.shvms.in/live/sess_1", "no join token in what is copied or shared")
        XCTAssertTrue(LiveRideLink.isWatchOnly(link), "so the message is the watch-only one")
        let message = LiveRideSheetStrings.shareMessage(.cycle, link: link, localeCode: "en")
        XCTAssertTrue(message.contains(link))
        XCTAssertFalse(message.contains(token))
    }

    func testAHostWhoLeftJoiningOnKeepsTheJoinLinkAndATogglePersists() throws {
        restoredHostRelays(allowsJoining: true)
        let manager = makeManager()
        var kept: [Bool] = []
        manager.onAllowsJoiningChanged = { kept.append($0) }
        XCTAssertTrue(manager.allowsJoining)
        XCTAssertEqual(manager.linkToShare, "https://trackme.shvms.in/live/sess_1#\(token)")

        manager.allowsJoining = false
        XCTAssertEqual(kept, [false], "kept with the share, for the next relaunch")
        manager.relaysChanged()
        XCTAssertFalse(manager.allowsJoining, "an already restored session isn't overwritten by the relays")
    }

    func testStoppingARestoredHostTurnsJoiningBackOnForTheNextRide() async {
        restoredHostRelays(allowsJoining: false)
        let manager = makeManager()
        await manager.stopOrLeave()
        manager.relaysChanged()
        XCTAssertTrue(manager.allowsJoining, "the share still winding down doesn't bring the opt-out back")
        share = LiveShareSnapshot()
        group = GroupSessionState()
        manager.relaysChanged()
        XCTAssertTrue(manager.allowsJoining)
        XCTAssertEqual(manager.state, LiveRideState())
    }

    // MARK: A restored session that ends without Stop sharing (Round 3, 27 Dec)

    func testARestoredHostWhoseRideEndsStartsTheNextRideWithJoiningOn() {
        // The rider stops the ride, or its time runs out: the relays end on their own, and
        // `relaysEnded` only sees sessions started in this launch.
        let endings: [(String, LiveShareSnapshot, GroupEndNotice?)] = [
            ("ride stopped", LiveShareSnapshot(isActive: false, sessionId: "sess_1", allowsJoining: true), nil),
            ("time ran out", LiveShareSnapshot(isActive: false, isExpired: true, sessionId: "sess_1", allowsJoining: true),
             GroupEndNotice(reason: .expired, rideStillRecording: false)),
        ]
        for (ending, endedShare, endNotice) in endings {
            restoredHostRelays(allowsJoining: false)
            notice = nil
            let manager = makeManager()
            var kept: [Bool] = []
            manager.onAllowsJoiningChanged = { kept.append($0) }
            XCTAssertFalse(manager.allowsJoining, ending)

            share = endedShare
            group = GroupSessionState()
            notice = endNotice
            manager.relaysChanged()
            XCTAssertEqual(manager.state.status, .idle, ending)
            XCTAssertTrue(manager.allowsJoining, "\(ending): on again for the next ride")
            XCTAssertEqual(kept, [true], "\(ending): the live share kept in step")
            XCTAssertNil(manager.linkToShare, ending)
        }
    }

    func testARestoredHostStillSharingKeepsJoiningOffAsTheRelaysMove() {
        restoredHostRelays(allowsJoining: false)
        let manager = makeManager()
        share.activeViewers = 3
        group = liveGroup(riders: 2, leader: true)
        group.inviteToken = token
        manager.relaysChanged()
        XCTAssertTrue(manager.state.isActive)
        XCTAssertFalse(manager.allowsJoining, "only the session's end turns it back on")
    }
}
