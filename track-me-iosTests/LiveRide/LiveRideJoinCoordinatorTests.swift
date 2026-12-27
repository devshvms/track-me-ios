import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): joining from a link, as Android's `LiveRideJoinCoordinatorTest` checks it:
/// location before any seat, the recording in the host's activity, and the seat released when the
/// recording can't start.
@MainActor
final class LiveRideJoinCoordinatorTests: XCTestCase {
    private final class FakeBackend: LiveRideBackend {
        /// No relays here, so the manager keeps the state the join set.
        let tracksLocalRelays = false
        var joinResult: Result<LiveRideJoined, Error> = .success(LiveRideJoined(
            sessionId: "sess_1", groupId: "grp_1", shareLink: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv",
            joinCode: "ABCD2345", expiresAtMillis: 2_000_000))
        var calls: [String] = []

        func startHostSession(_ request: LiveRideHostRequest) async throws -> LiveRideStarted {
            calls.append("start")
            throw GroupJoinClientError.signedOut
        }
        func joinSession(_ invite: LiveRideDeepLink) async throws -> LiveRideJoined {
            calls.append("join")
            return try joinResult.get()
        }
        func stopHostSession(reason: String, stopKind: LiveShareStopKind) async { calls.append("stop") }
        func leaveJoinedSession() async { calls.append("leave") }
    }

    private let backend = FakeBackend()
    private let invite = LiveRideDeepLink(sessionId: "sess_1", inviteToken: "AbCdEfGhIjKlMnOpQrStUv")
    private var started: [RidePersona] = []

    private func makeManager() -> LiveRideManager {
        LiveRideManager(backend: backend, relays: { (LiveShareSnapshot(), GroupSessionState(), nil) },
                        nowMillis: { 1_000_000 }, report: { _ in })
    }

    private func join(
        auth: LocationAuth = .whenInUse,
        fullAccuracy: Bool = true,
        recording: Bool = false,
        recorderStarts: Bool = true,
        manager: LiveRideManager? = nil
    ) async -> LiveRideJoinCoordinator.Outcome {
        await LiveRideJoinCoordinator.joinAndStartRecorder(
            auth: auth, hasFullAccuracy: fullAccuracy, invite: invite, activity: .walk, watchersCount: 3,
            manager: manager ?? makeManager(), isRecording: { recording },
            startRecorder: { [unowned self] persona in started.append(persona); return recorderStarts },
            localeCode: "en"
        )
    }

    func testLocationComesBeforeAnySeat() async {
        let notAsked = await join(auth: .notDetermined)
        let denied = await join(auth: .denied)
        let restricted = await join(auth: .restricted)
        let approximate = await join(auth: .always, fullAccuracy: false)
        XCTAssertEqual(notAsked, .locationRequired(.request))
        XCTAssertEqual(denied, .locationRequired(.deniedRecovery))
        XCTAssertEqual(restricted, .locationRequired(.deniedRecovery))
        XCTAssertEqual(approximate, .locationRequired(.precise), "riders on one map need precise positions")
        XCTAssertEqual(backend.calls, [], "no seat is taken without location")
        XCTAssertEqual(started, [])
    }

    func testAJoinStartsTheRidersOwnRecordingInTheHostsActivity() async {
        let manager = makeManager()
        let outcome = await join(manager: manager)
        XCTAssertEqual(outcome, .joinedAndStarted)
        XCTAssertEqual(backend.calls, ["join"])
        XCTAssertEqual(started, [.walk])
        XCTAssertEqual(manager.state.role, .joinedRider)
        XCTAssertEqual(manager.state.watchersCount, 3)
    }

    func testARiderAlreadyRecordingKeepsThatRide() async {
        let outcome = await join(recording: true)
        XCTAssertEqual(outcome, .joinedAndStarted)
        XCTAssertEqual(started, [], "the current ride carries on")
    }

    func testTheSeatIsReleasedWhenTheRecordingCannotStart() async {
        let manager = makeManager()
        let outcome = await join(recorderStarts: false, manager: manager)
        XCTAssertEqual(outcome, .failed(message: "Couldn't join this live ride. Try again."))
        XCTAssertEqual(backend.calls, ["join", "leave"])
        XCTAssertFalse(manager.state.isActive)
    }

    func testAFailedJoinStartsNoRecordingAndSaysWhy() async {
        backend.joinResult = .failure(GroupHttpError(statusCode: 409, code: "GROUP_FULL", retryAfter: nil))
        let outcome = await join()
        XCTAssertEqual(outcome, .failed(message: LocalizationHelper.localized("This group is full.")))
        XCTAssertEqual(started, [])
    }

    func testErrorsAreWordedAsOnAndroid() {
        let fallback = "Couldn't join this live ride. Try again."
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: GroupHttpError(statusCode: 404, code: "GROUP_NOT_FOUND", retryAfter: nil), localeCode: "en"),
                       LocalizationHelper.localized("This group could not be found."))
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: GroupHttpError(statusCode: 410, code: "EXPIRED", retryAfter: nil), localeCode: "en"),
                       LocalizationHelper.localized("This invite has expired or the group has ended."))
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: GroupHttpError(statusCode: 429, code: nil, retryAfter: 7200), localeCode: "en"),
                       LocalizationHelper.localized("You've reached the daily group limit. Please try again later."))
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: GroupJoinClientError.signedOut, localeCode: "en"),
                       LocalizationHelper.localized("Sign in to join a group"))
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: GroupHttpError(statusCode: 500, code: "BOOM", retryAfter: nil), localeCode: "en"),
                       fallback, "an unknown reason reads as Live ride's own failure, not the group's")
        XCTAssertEqual(LiveRideJoinCoordinator.message(for: URLError(.timedOut), localeCode: "en"), fallback)
    }
}
