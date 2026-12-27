import XCTest
@testable import track_me_ios

/// TASK-468 E1 (Product, 27 Dec 07:05): with the app's Live ride on and the relay's off, sharing
/// falls back to a plain live share, watch only, instead of "Couldn't start live ride".
@MainActor
final class LiveRideWatchOnlyFallbackTests: XCTestCase {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    // MARK: The relay's answer

    func testOnlyA409WithLiveRideDisabledMeansTheRelaysSwitchIsOff() {
        XCTAssertTrue(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"code":"LIVE_RIDE_DISABLED"}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"code":"TOKEN_IN_USE"}"#)),
                       "a collision gets fresh material instead")
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data(#"{"error":"Maximum 5 Trusted Watchers reached."}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 400, data: data(#"{"code":"LIVE_RIDE_DISABLED"}"#)))
        XCTAssertFalse(LiveSharingManager.isLiveRideDisabled(statusCode: 409, data: data("not json")))
    }

    // MARK: Retries

    func testACollisionOrALostReplyIsRetriedButTheSwitchBeingOffIsNot() {
        typealias Backend = PairedLiveRideBackend
        XCTAssertEqual(Backend.retry(after: .failure(.http(statusCode: 409, retryAfterSeconds: nil))), .freshMaterial)
        XCTAssertEqual(Backend.retry(after: .failure(.transport)), .sameMaterial)
        XCTAssertNil(Backend.retry(after: .failure(.liveRideDisabled)), "a retry can't turn the relay's switch on")
        XCTAssertNil(Backend.retry(after: .failure(.http(statusCode: 429, retryAfterSeconds: 60))))
        XCTAssertNil(Backend.retry(after: .failure(.signedOut)))
        XCTAssertNil(Backend.retry(after: .success("sess_1")))
    }

    // MARK: A start without a group

    func testAStartWithoutItsGroupIsAPlainShare() {
        let group = PairedLiveShareStart(sessionId: "sess_1", groupId: "grp_1", joinCode: "ABCD2345")
        XCTAssertEqual(PairedLiveRideBackend.pairedGroup(group, sessionId: "sess_1"), group)
        XCTAssertNil(PairedLiveRideBackend.pairedGroup(nil, sessionId: "sess_1"),
                     "a relay from before TASK-467 ignores liveRide and names no group")
        XCTAssertNil(PairedLiveRideBackend.pairedGroup(group, sessionId: "sess_2"), "another start's group")
    }

    func testAWatchOnlyStartHasNoGroupNoCodeAndALinkWithoutAToken() {
        let started = PairedLiveRideBackend.watchOnlyStarted(sessionId: "sess_1", expiresAtMillis: 2_000_000,
                                                             notifiedWatchersCount: 2, sharedWatcherNames: ["Sam"])
        XCTAssertNil(started.groupId)
        XCTAssertNil(started.joinCode)
        XCTAssertEqual(started.shareLink, LiveRideLink.buildShareURL(sessionId: "sess_1", inviteToken: nil))
        XCTAssertFalse(started.shareLink.contains("#"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken(started.shareLink))
        XCTAssertEqual(started.expiresAtMillis, 2_000_000)
        XCTAssertEqual(started.notifiedWatchersCount, 2)
        XCTAssertEqual(started.sharedWatcherNames, ["Sam"])
    }

    func testOnlyASessionLinkWithATokenCarriesJoining() {
        XCTAssertTrue(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"))
        XCTAssertTrue(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1?invite=t"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/sess_1"))
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/g/#AbCdEfGhIjKlMnOpQrStUv"), "a legacy invite")
        XCTAssertFalse(LiveRideLink.carriesJoinToken("https://trackme.shvms.in/live/"))
    }

    // MARK: What the host sees

    func testAWatchOnlyHostHasNoLetFriendsJoinSwitch() throws {
        var state = LiveRideState()
        state.status = .active
        state.role = .host
        state.sessionId = "sess_1"
        state.activity = .cycle
        state.shareLink = "https://trackme.shvms.in/live/sess_1"
        let watchOnly = LiveRideSharePresentation(state: state, activity: .cycle, isAuthenticated: true,
                                                  isRecordingActive: true, offersRideWithoutLive: false,
                                                  shareLiveEnabled: true, localeCode: "en")
        let board = try XCTUnwrap(watchOnly.board)
        XCTAssertFalse(board.showsLetJoin, "nobody can join a plain share, so there's nothing to turn on")
        XCTAssertEqual(board.linkText, "trackme.shvms.in/live/sess_1")

        state.groupId = "grp_1"
        state.shareLink = "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"
        let paired = LiveRideSharePresentation(state: state, activity: .cycle, isAuthenticated: true,
                                               isRecordingActive: true, offersRideWithoutLive: false,
                                               shareLiveEnabled: true, localeCode: "en")
        XCTAssertEqual(paired.board?.showsLetJoin, true)
    }

    func testAWatchOnlyHostStaysLiveOnTheLiveShareAlone() {
        var local = LiveRideState()
        local.status = .active
        local.role = .host
        local.sessionId = "sess_1"
        local.shareLink = "https://trackme.shvms.in/live/sess_1"
        local.expiresAtMillis = 2_000_000
        let merged = LiveRideMerge.merge(local: local,
                                         liveShare: LiveShareSnapshot(isActive: true, sessionId: "sess_1", activeViewers: 1),
                                         group: GroupSessionState(), endNotice: nil, now: 1_000_000)
        XCTAssertEqual(merged.status, .active, "no group to wait for")
        XCTAssertNil(merged.groupId)
        XCTAssertEqual(merged.watchersCount, 1)
    }

    // MARK: Product's watch-only copy (27 Dec 08:06)

    func testTheWatchOnlyTextsAreProductsWordForWordInEveryLanguage() {
        let body: [String: String] = [
            "en": "Anyone with the link can watch you on a map.",
            "es": "Cualquiera con el enlace puede verte en un mapa.",
            "fr": "Toute personne ayant le lien peut vous suivre sur une carte.",
            "de": "Alle mit dem Link sehen dich auf einer Karte.",
            "hi": "लिंक वाला कोई भी आपको मैप पर देख सकता है।",
            "ja": "リンクを知っている人は誰でも地図であなたを見られます。",
            "zh-Hans": "任何拥有链接的人都可以在地图上看到你。",
        ]
        let message: [String: String] = [
            "en": "Watch me live on the map: %1$@",
            "es": "Sígueme en vivo en el mapa: %1$@",
            "fr": "Suivez-moi en direct sur la carte : %1$@",
            "de": "Verfolge mich live auf der Karte: %1$@",
            "hi": "मुझे मैप पर लाइव देखें: %1$@",
            "ja": "地図でライブ中の私を見てね：%1$@",
            "zh-Hans": "在地图上实时看我的位置：%1$@",
        ]
        for (language, text) in body {
            XCTAssertEqual(LiveRideSheetStrings.text("liveShareBodyWatchOnly", localeCode: language), text, language)
        }
        for (language, text) in message {
            XCTAssertEqual(LiveRideSheetStrings.text("liveShareMessageWatchOnly", localeCode: language), text, language)
        }
    }

    func testOnlyASessionLinkWithoutATokenIsWatchOnly() {
        XCTAssertTrue(LiveRideLink.isWatchOnly("https://trackme.shvms.in/live/sess_1"))
        XCTAssertFalse(LiveRideLink.isWatchOnly("https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"))
        XCTAssertFalse(LiveRideLink.isWatchOnly("https://trackme.shvms.in/g/#AbCdEfGhIjKlMnOpQrStUv"), "a legacy invite can be joined")
    }

    func testAWatchOnlyLinkIsSharedWithTheWatchOnlyMessage() {
        let watchOnly = "https://trackme.shvms.in/live/sess_1"
        XCTAssertEqual(LiveRideSheetStrings.shareMessage(.walk, link: watchOnly, localeCode: "en"),
                       "Watch me live on the map: https://trackme.shvms.in/live/sess_1")
        XCTAssertEqual(LiveRideSheetStrings.shareMessage(.walk, link: watchOnly, localeCode: "de"),
                       "Verfolge mich live auf der Karte: https://trackme.shvms.in/live/sess_1")
        let joinable = "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv"
        XCTAssertEqual(LiveRideSheetStrings.shareMessage(.walk, link: joinable, localeCode: "en"),
                       "Join or watch my live walk on TrackMe: \(joinable)")
    }

    func testTheBoardNeverSaysFriendsCanJoinAWatchOnlyLink() throws {
        func board(link: String, linkToShare: String? = nil) throws -> LiveRideSharePresentation.ActiveBoard {
            var state = LiveRideState()
            state.status = .active
            state.role = .host
            state.sessionId = "sess_1"
            state.activity = .walk
            state.shareLink = link
            return try XCTUnwrap(LiveRideSharePresentation(
                state: state, activity: .walk, isAuthenticated: true, isRecordingActive: true,
                offersRideWithoutLive: false, shareLiveEnabled: true, linkToShare: linkToShare, localeCode: "en").board)
        }
        let watchOnlyBody = "Anyone with the link can watch you on a map."
        XCTAssertEqual(try board(link: "https://trackme.shvms.in/live/sess_1").body, watchOnlyBody, "a server without Live ride")
        XCTAssertEqual(try board(link: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv",
                                 linkToShare: "https://trackme.shvms.in/live/sess_1").body,
                       watchOnlyBody, "Let friends join off")
        XCTAssertEqual(try board(link: "https://trackme.shvms.in/live/sess_1#AbCdEfGhIjKlMnOpQrStUv").body,
                       "Anyone with the link can watch you on a map. Friends with TrackMe can also join and walk with you.")
    }
}
