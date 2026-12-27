import XCTest
@testable import track_me_ios

/// TASK-468 item 2 (iOS #78 review): the group a phone hosts for a Live ride lives and dies with
/// its live share. It ends here when the share stops, and it is not restored when the share did
/// not come back after a kill. A notice about an ended group never carries into the next one.
@MainActor
final class PairedGroupLifecycleTests: XCTestCase {
    private let suiteName = "PairedGroupLifecycleTests"

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func record(leader: Bool = true, paired: String? = "sess_1") -> GroupSessionStore.Record {
        GroupSessionStore.Record(groupId: "grp_1", joinCode: "ABCD2345", isLeader: leader,
                                 expiresAtMillis: 4_000_000_000_000, maxMembers: 5, rev: 1,
                                 hasStarted: true, pairedLiveSessionId: paired)
    }

    private func manager() -> GroupRideManager {
        GroupRideManager(store: GroupSessionStore(defaults: UserDefaults(suiteName: suiteName)!))
    }

    private func liveGroup(_ id: String = "grp_1", leader: Bool = true, paired: String? = "sess_1") -> GroupSessionState {
        var g = GroupSessionState()
        g.status = .live
        g.groupId = id
        g.isLeader = leader
        g.pairedLiveSessionId = paired
        return g
    }

    // MARK: Relaunch

    func testAHostsGroupIsRestoredOnlyWithTheShareItWasMadeFor() {
        XCTAssertTrue(GroupRideManager.keepsRestoredGroup(record(), activeLiveSessionId: "sess_1"))
        XCTAssertFalse(GroupRideManager.keepsRestoredGroup(record(), activeLiveSessionId: nil),
                       "the share was abandoned or discarded at launch")
        XCTAssertFalse(GroupRideManager.keepsRestoredGroup(record(), activeLiveSessionId: "sess_2"))
        XCTAssertTrue(GroupRideManager.keepsRestoredGroup(record(leader: false, paired: nil), activeLiveSessionId: nil),
                      "a rider who joined keeps the group: the host's share isn't theirs")
        XCTAssertTrue(GroupRideManager.keepsRestoredGroup(record(paired: nil), activeLiveSessionId: nil),
                      "a group made without a live share is untouched")
    }

    func testTheRecordKeepsItsShareAndOlderRecordsReadWithout() throws {
        let saved = try JSONEncoder().encode(record())
        XCTAssertEqual(try JSONDecoder().decode(GroupSessionStore.Record.self, from: saved).pairedLiveSessionId, "sess_1")

        let older = Data(#"{"groupId":"grp_1","joinCode":"ABCD2345","isLeader":true,"expiresAtMillis":4000000000000,"maxMembers":5,"rev":1}"#.utf8)
        let decoded = try JSONDecoder().decode(GroupSessionStore.Record.self, from: older)
        XCTAssertNil(decoded.pairedLiveSessionId)
        XCTAssertTrue(GroupRideManager.keepsRestoredGroup(decoded, activeLiveSessionId: nil))
    }

    // MARK: The share stops

    func testTheHostsGroupEndsWhenItsShareStopsWithNoNotice() {
        let groups = manager()
        groups.state = liveGroup()
        groups.pairedLiveShareStopped(sessionId: "sess_2")
        XCTAssertTrue(groups.state.isActive, "another share's stop leaves it alone")

        groups.pairedLiveShareStopped(sessionId: "sess_1")
        XCTAssertFalse(groups.state.isActive, "no more position syncs after the ride ended")
        XCTAssertNil(groups.endNotice, "the host ended it: no \"This group has ended.\" for them")
    }

    func testARiderOrACommunityGroupIsNotEndedByAShareStopping() {
        let rider = manager()
        rider.state = liveGroup(leader: false)
        rider.pairedLiveShareStopped(sessionId: "sess_1")
        XCTAssertTrue(rider.state.isActive)

        let community = manager()
        community.state = liveGroup(paired: nil)
        community.pairedLiveShareStopped(sessionId: "sess_1")
        XCTAssertTrue(community.state.isActive)
    }

    // MARK: End notices

    func testANoticeAboutAnEndedGroupClearsWhenTheNextGroupStarts() {
        let groups = manager()
        groups.endNotice = GroupEndNotice(reason: .ended, rideStillRecording: false)
        groups.state = liveGroup("grp_2", leader: false, paired: nil)
        XCTAssertNil(groups.endNotice, "joining, starting or restoring another group clears it")

        groups.endNotice = GroupEndNotice(reason: .ended, rideStillRecording: false)
        groups.state.status = .degraded
        XCTAssertNotNil(groups.endNotice, "the same group changing status keeps it")
        groups.state = GroupSessionState()
        XCTAssertNotNil(groups.endNotice, "and so does the group going away")
    }
}
