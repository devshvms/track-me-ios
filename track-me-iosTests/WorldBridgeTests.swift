import XCTest
@testable import track_me_ios

/// TASK-456: the iOS side of the SCOPE_1.9.8 §4 bridge contract.
final class WorldBridgeTests: XCTestCase {
    // MARK: Host → world

    func testCallsWithoutArgumentsHaveEmptyParentheses() throws {
        XCTAssertEqual(try WorldCommand.pause.javaScript(), "window.TrackMeWorld.pause()")
        XCTAssertEqual(try WorldCommand.resume.javaScript(), "window.TrackMeWorld.resume()")
    }

    func testInitEncodesEveryFieldWithSortedKeys() throws {
        let options = WorldInitOptions(
            dpr: 1.875, quality: .auto, reduceMotion: false, lang: "de",
            strings: ["hud.next": "Nächster Halt"],
            data: Data(#"{"checkpoints":[{"id":"marina","minutes":0}]}"#.utf8)
        )
        XCTAssertEqual(
            try WorldCommand.initialize(options).javaScript(),
            #"window.TrackMeWorld.init({"data":{"checkpoints":[{"id":"marina","minutes":0}]},"dpr":1.875,"lang":"de","quality":"auto","reduceMotion":false,"strings":{"hud.next":"Nächster Halt"}})"#
        )
    }

    func testInitRejectsWorldDataThatIsNotJSON() {
        let options = WorldInitOptions(dpr: 2, quality: .low, reduceMotion: true, lang: "en", strings: [:], data: Data("not json".utf8))
        XCTAssertThrowsError(try WorldCommand.initialize(options).javaScript()) { error in
            XCTAssertEqual(error as? WorldCommand.EncodingError, .invalidWorldData)
        }
    }

    func testNonFiniteNumbersThrowInsteadOfBreakingTheCall() {
        let options = WorldInitOptions(dpr: .nan, quality: .low, reduceMotion: true, lang: "en", strings: [:], data: Data("{}".utf8))
        XCTAssertThrowsError(try WorldCommand.initialize(options).javaScript())
        XCTAssertThrowsError(try WorldCommand.setTime(hour: .infinity).javaScript())
    }

    func testHostStringsCannotBreakOutOfTheCall() throws {
        let hostile = #""); alert(1); ("#
        let options = WorldInitOptions(dpr: 2, quality: .high, reduceMotion: false, lang: "en", strings: ["x": hostile], data: Data("{}".utf8))
        let js = try WorldCommand.initialize(options).javaScript()
        XCTAssertTrue(js.contains(#""x":"\"); alert(1); (""#), js)
        XCTAssertTrue(js.hasSuffix("})"))
    }

    func testSetProgressOmitsGlowWhenNoTripJustFinished() throws {
        XCTAssertEqual(try WorldCommand.setProgress(minutes: 120, glowFromMinutes: nil).javaScript(),
                       #"window.TrackMeWorld.setProgress({"minutes":120})"#)
        XCTAssertEqual(try WorldCommand.setProgress(minutes: 120, glowFromMinutes: 95).javaScript(),
                       #"window.TrackMeWorld.setProgress({"glowFromMinutes":95,"minutes":120})"#)
    }

    func testSetProgressKeepsGlowWithinTotal() throws {
        XCTAssertEqual(try WorldCommand.setProgress(minutes: -5, glowFromMinutes: 10).javaScript(),
                       #"window.TrackMeWorld.setProgress({"glowFromMinutes":0,"minutes":0})"#)
    }

    func testSeasonUppercasesCountryAndClampsMonth() throws {
        XCTAssertEqual(try WorldCommand.setSeason(country: "in", month: 11).javaScript(),
                       #"window.TrackMeWorld.setSeason({"country":"IN","month":11})"#)
        XCTAssertEqual(try WorldCommand.setSeason(country: "DE", month: 12).javaScript(),
                       #"window.TrackMeWorld.setSeason({"country":"DE","month":11})"#)
    }

    func testTimeIsClampedToADay() throws {
        XCTAssertEqual(try WorldCommand.setTime(hour: 6.5).javaScript(), #"window.TrackMeWorld.setTime({"hour":6.5})"#)
        XCTAssertEqual(try WorldCommand.setTime(hour: 30).javaScript(), #"window.TrackMeWorld.setTime({"hour":24})"#)
    }

    func testPeersAreAlwaysEmptyIn198() throws {
        XCTAssertEqual(try WorldCommand.setPeers.javaScript(), "window.TrackMeWorld.setPeers([])")
    }

    func testEveryCameraPresetEncodes() throws {
        for preset in WorldCameraPreset.allCases {
            XCTAssertEqual(try WorldCommand.camera(preset).javaScript(),
                           #"window.TrackMeWorld.camera({"preset":"\#(preset.rawValue)"})"#)
        }
    }

    func testOnlySnapshotReturnsAPromise() throws {
        XCTAssertTrue(WorldCommand.snapshot(width: 1080, height: 1350).returnsPromise)
        XCTAssertEqual(try WorldCommand.snapshot(width: 1080, height: 1350).javaScript(),
                       #"window.TrackMeWorld.snapshot({"h":1350,"w":1080})"#)
        // Postcards (§16): the checkpoint id goes along; blank ids are dropped, sizes clamp to the
        // world's 1...4096.
        XCTAssertEqual(try WorldCommand.snapshot(width: 720, height: 900, checkpoint: "gate").javaScript(),
                       #"window.TrackMeWorld.snapshot({"checkpoint":"gate","h":900,"w":720})"#)
        XCTAssertEqual(try WorldCommand.snapshot(width: 720, height: 900, checkpoint: "  ").javaScript(),
                       #"window.TrackMeWorld.snapshot({"h":900,"w":720})"#)
        XCTAssertEqual(try WorldCommand.snapshot(width: 9000, height: 0).javaScript(),
                       #"window.TrackMeWorld.snapshot({"h":1,"w":4096})"#)
        XCTAssertFalse(WorldCommand.camera(.home).returnsPromise)
        XCTAssertFalse(WorldCommand.pause.returnsPromise)
    }

    func testReplayNeverRunsBackwards() throws {
        XCTAssertEqual(try WorldCommand.replayTrip(fromMinutes: 90, toMinutes: 120).javaScript(),
                       #"window.TrackMeWorld.replayTrip({"fromMinutes":90,"toMinutes":120})"#)
        XCTAssertEqual(try WorldCommand.replayTrip(fromMinutes: 90, toMinutes: 60).javaScript(),
                       #"window.TrackMeWorld.replayTrip({"fromMinutes":90,"toMinutes":90})"#)
    }

    // MARK: World → host

    private func decode(_ body: [String: Any]) -> WorldEvent? { WorldEvent.decode(body) }

    func testDecodesReadyFromADictionaryAndRoundsMilliseconds() {
        XCTAssertEqual(decode(["type": "ready", "firstFrameMs": 1234.6, "tier": "medium"]),
                       .ready(firstFrameMs: 1235, tier: .medium))
    }

    func testDecodesAJSONStringBody() {
        XCTAssertEqual(WorldEvent.decode(#"{"type":"tier","tier":"low","fpsMedian":27.5,"reason":"auto_step_down"}"#),
                       .tier(.low, fpsMedian: 27.5, reason: "auto_step_down"))
    }

    func testDecodesEveryOtherEventType() {
        XCTAssertEqual(decode(["type": "checkpointTap", "id": "river_bridge"]), .checkpointTap(id: "river_bridge"))
        XCTAssertEqual(decode(["type": "crossed", "ids": ["city_gate", "river_bridge"]]),
                       .crossed(ids: ["city_gate", "river_bridge"]))
        XCTAssertEqual(decode(["type": "crossed", "ids": [String]()]), .crossed(ids: []))
        XCTAssertEqual(decode(["type": "contextLost"]), .contextLost)
        XCTAssertEqual(decode(["type": "contextRestored"]), .contextRestored)
        XCTAssertEqual(decode(["type": "error", "code": "no_webgl"]), .error(code: "no_webgl"))
        XCTAssertEqual(decode(["type": "error"]), .error(code: "unknown"))
    }

    func testIgnoresUnknownTypesAndMalformedMessages() {
        XCTAssertNil(decode(["type": "somethingNew", "x": 1]))
        XCTAssertNil(decode(["firstFrameMs": 10]))
        XCTAssertNil(WorldEvent.decode("not json"))
        XCTAssertNil(WorldEvent.decode(42))
        XCTAssertNil(decode(["type": "ready", "firstFrameMs": 900, "tier": "ultra"]))
        XCTAssertNil(decode(["type": "ready", "firstFrameMs": -1, "tier": "low"]))
        XCTAssertNil(decode(["type": "ready", "firstFrameMs": true, "tier": "low"]))
        XCTAssertNil(decode(["type": "checkpointTap", "id": ""]))
        XCTAssertNil(decode(["type": "crossed", "ids": "city_gate"]))
    }

    func testHandlerAndNamespaceNamesAreStable() {
        // Ruled 24 Dec (SCOPE_1.9.8 §4); changing any breaks the world module and Android parity.
        XCTAssertEqual(WorldBridge.namespace, "TrackMeWorld")
        XCTAssertEqual(WorldBridge.hostObjectName, "TrackMeHost")
        XCTAssertEqual(WorldBridge.messageHandlerName, "trackmeHost")
    }

    func testHostShimMapsTrackMeHostOntoTheHandler() {
        XCTAssertEqual(WorldBridge.hostShimSource,
                       "window.TrackMeHost = Object.freeze({ postMessage: function (s) { window.webkit.messageHandlers.trackmeHost.postMessage(s); } });")
    }
}
