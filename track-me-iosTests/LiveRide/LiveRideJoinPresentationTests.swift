import XCTest
@testable import track_me_ios

/// TASK-468 (iOS): the join sheet's states, laid out as the LiveJoin board, and the session's
/// `liveRide` block, as Android's repository reads it.
@MainActor
final class LiveRideJoinPresentationTests: XCTestCase {
    private let joinLink = LiveRideDeepLink(sessionId: "sess_1", inviteToken: "AAAAAAAAAAAAAAAAAAAAAA")
    private let watchLink = LiveRideDeepLink(sessionId: "sess_1")

    private func snapshot(username: String = "Asha", status: String = "active", liveRide: LiveRideMetadata?) -> LiveSessionSnapshot {
        LiveSessionSnapshot(
            sessionId: "sess_1", username: username, status: status,
            stopReason: nil, endReason: nil, endedAt: nil, destination: nil, deadlineAt: nil,
            lastLocation: nil, path: [], liveRide: liveRide
        )
    }

    private func present(
        _ invite: LiveRideDeepLink,
        _ snapshot: LiveSessionSnapshot?,
        fetching: Bool = false,
        ended: Bool = false,
        signedIn: Bool = true,
        joining: Bool = false,
        error: String? = nil
    ) -> LiveRideJoinPresentation {
        LiveRideJoinPresentation(
            invite: invite, snapshot: snapshot, isFetchingPreview: fetching, sessionEndedOrMissing: ended,
            isAuthenticated: signedIn, isJoining: joining, errorMessage: error, localeCode: "en"
        )
    }

    // MARK: - The sheet

    func testAJoinLinkOffersJoinWordedByTheHostsActivityAndWatchBesideIt() {
        let walk = LiveRideMetadata(activity: .walk, counts: LiveRideCounts(riders: 2, watchers: 3))
        let state = present(joinLink, snapshot(liveRide: walk))
        XCTAssertEqual(state.title, "Asha's live walk")
        XCTAssertEqual(state.ridersCount, 2)
        XCTAssertEqual(state.ridersAccessibilityLabel, "2 walking")
        XCTAssertEqual(state.ridersSystemImage, "figure.walk")
        XCTAssertEqual(state.watchersAccessibilityLabel, "3 watching")
        XCTAssertEqual(state.liveBadge, "Live")
        XCTAssertNil(state.watchOnlyBadge)
        XCTAssertEqual(state.join, .join(label: "Join and walk"))
        XCTAssertEqual(state.watch, .secondary(sessionId: "sess_1"))
        XCTAssertEqual(state.joinConsent,
                       "Joining starts your own recording. Everyone who joins sees each other on the map until they stop.")
        XCTAssertEqual(state.watchersCount, 3)
        XCTAssertEqual(state.watchLabel, "Watch")
        XCTAssertEqual(state.cancelLabel, "Cancel")
    }

    func testAWatchOnlyLinkShowsWatchAsTheMainActionAndNoJoin() {
        let state = present(watchLink, snapshot(liveRide: nil))
        XCTAssertEqual(state.join, .hidden)
        XCTAssertEqual(state.watch, .primary(sessionId: "sess_1"))
        XCTAssertEqual(state.watchOnlyBadge, "Shared to watch only", "no invite")
        XCTAssertNil(state.joinConsent)
        XCTAssertEqual(state.title, "Asha's live ride", "no activity reads as a cycle, as on Android")
        XCTAssertNil(state.ridersCount, "an unknown count isn't shown")
        XCTAssertNil(state.watchersAccessibilityLabel)
    }

    func testSignedOutJoinAsksToSignIn() {
        let state = present(joinLink, snapshot(liveRide: nil), signedIn: false)
        XCTAssertEqual(state.join, .signInToJoin(label: "Sign in to join"))
        XCTAssertEqual(state.watch, .secondary(sessionId: "sess_1"), "watching needs no account")
    }

    func testAnEndedSessionOffersNeitherJoinNorWatch() {
        let state = present(joinLink, nil, ended: true)
        XCTAssertEqual(state.join, .hidden)
        XCTAssertEqual(state.watch, .hidden)
        XCTAssertEqual(state.endedNotice, "This live share has ended")
        XCTAssertNil(state.joinConsent, "nothing to join once it has ended")
        XCTAssertNil(state.liveBadge)
        XCTAssertNil(state.subtitle)
        XCTAssertNil(present(watchLink, nil, ended: true).watchOnlyBadge, "an ended link isn't badged")
    }

    func testWhileFetchingTheSheetShowsLoadingAndTheActivityFallsBackToRide() {
        let state = present(joinLink, nil, fetching: true)
        XCTAssertEqual(state.loadingLine, "Loading live location…")
        XCTAssertEqual(state.title, "Live ride", "the no-name title until the session is read")
        XCTAssertEqual(state.join, .join(label: "Join and ride"))
        XCTAssertNil(state.subtitle)
        XCTAssertNil(state.liveBadge)
        XCTAssertNil(state.ridersCount)
        XCTAssertNil(state.watchOnlyBadge, "a join link is never badged watch-only")
    }

    func testWhileJoiningOnlyAWatchBesideJoinIsDisabled() {
        XCTAssertFalse(present(joinLink, nil, joining: true).isWatchEnabled)
        XCTAssertTrue(present(watchLink, nil, joining: true).isWatchEnabled)
        XCTAssertTrue(present(joinLink, nil).isWatchEnabled)
    }

    func testABlankErrorIsHiddenAndARealOneShown() {
        XCTAssertNil(present(joinLink, nil, error: "  ").errorMessage)
        XCTAssertEqual(present(joinLink, nil, error: "Couldn't join this live ride. Try again.").errorMessage,
                       "Couldn't join this live ride. Try again.")
    }

    func testTheSheetFollowsTheAppLanguage() {
        let car = LiveRideMetadata(activity: .car, counts: LiveRideCounts(riders: 1, watchers: nil))
        let state = LiveRideJoinPresentation(
            invite: joinLink, snapshot: snapshot(liveRide: car), isFetchingPreview: false,
            sessionEndedOrMissing: false, isAuthenticated: true, isJoining: false, errorMessage: nil,
            localeCode: "de"
        )
        XCTAssertEqual(state.join, .join(label: "Mitfahren"))
        XCTAssertEqual(state.watchLabel, "Zuschauen")
        XCTAssertEqual(state.ridersAccessibilityLabel, "1 fährt")
    }

    func testTheSubtitleReadsActivityDurationAndDistanceFromTheSession() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let startedAt = ISO8601DateFormatter().string(from: now.addingTimeInterval(-18 * 60))
        // About 6.2 km due north: 0.0558° of latitude.
        let path = [LiveViewerPoint(lat: 12.9, lng: 77.6), LiveViewerPoint(lat: 12.9558, lng: 77.6)]
        let session = LiveSessionSnapshot(
            sessionId: "sess_1", username: "  Neha Rao ", status: "active", startedAt: startedAt,
            stopReason: nil, endReason: nil, endedAt: nil, destination: nil, deadlineAt: nil,
            lastLocation: nil, path: path,
            liveRide: LiveRideMetadata(activity: .cycle, counts: LiveRideCounts(riders: 3, watchers: 2))
        )
        let state = LiveRideJoinPresentation(
            invite: joinLink, snapshot: session, isFetchingPreview: false, sessionEndedOrMissing: false,
            isAuthenticated: true, isJoining: false, errorMessage: nil, now: now, localeCode: "en"
        )
        XCTAssertEqual(state.title, "Neha's live ride", "the host's first name")
        XCTAssertEqual(state.subtitle, "Cycling · 18 min · 6.2 km", "minutes, as on the board")
        XCTAssertEqual(state.route, path)
        XCTAssertEqual(state.hostPoint, path.last, "no last location: the route's end")
        XCTAssertEqual(state.ridersSystemImage, "bicycle")
    }

    func testTheFirstNameIsTheNamesFirstWord() {
        XCTAssertEqual(LiveRideJoinPresentation.firstName("Neha Rao"), "Neha")
        XCTAssertEqual(LiveRideJoinPresentation.firstName("  asha "), "asha")
        XCTAssertNil(LiveRideJoinPresentation.firstName("   "))
        XCTAssertNil(LiveRideJoinPresentation.firstName(nil))
    }

    // MARK: - The session's liveRide block

    func testTheSnapshotReadsTheLiveRideBlock() throws {
        let json = #"{"username":"Asha","status":"active","liveRide":{"activity":"run","riders":2,"watchers":0}}"#
        let parsed = try XCTUnwrap(LiveSessionViewerRepository.parseSnapshot(sessionId: "sess_1", data: Data(json.utf8)))
        XCTAssertEqual(parsed.liveRide, LiveRideMetadata(activity: .run, counts: LiveRideCounts(riders: 2, watchers: 0)))
    }

    func testAnOlderSessionWithoutTheBlockReadsNil() throws {
        let json = #"{"username":"Asha","status":"active"}"#
        let parsed = try XCTUnwrap(LiveSessionViewerRepository.parseSnapshot(sessionId: "sess_1", data: Data(json.utf8)))
        XCTAssertNil(parsed.liveRide)
    }

    func testUnknownCountsStayUnknownAndAnUnknownActivityIsACycle() {
        let meta = LiveSessionViewerRepository.parseLiveRide([
            "activity": "hovercraft", "riders": -1, "watchers": NSNull(),
        ] as [String: Any])
        XCTAssertEqual(meta, LiveRideMetadata(activity: .cycle, counts: LiveRideCounts(riders: nil, watchers: nil)))
        XCTAssertEqual(LiveSessionViewerRepository.parseLiveRide(["riders": true, "watchers": "3"])?.counts,
                       LiveRideCounts(riders: nil, watchers: nil), "a boolean or a string is not a count")
        XCTAssertNil(LiveSessionViewerRepository.parseLiveRide("not an object"))
    }
}
