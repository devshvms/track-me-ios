import CoreLocation
import XCTest
@testable import track_me_ios

/// TASK-474 (SCOPE_1.9.8 §14.1): the watch view's A → B → C cycle and the group ride camera.
@MainActor
final class LiveMapCameraTests: XCTestCase {
    private let host = CLLocationCoordinate2D(latitude: 12.9716, longitude: 77.5946)
    private let me = CLLocationCoordinate2D(latitude: 12.9800, longitude: 77.6000)

    func testWatchCycleWithLocationGoesHostYouBothHost() {
        XCTAssertEqual(LiveWatchCamera.next(after: .host, access: .allowed), .you)
        XCTAssertEqual(LiveWatchCamera.next(after: .you, access: .allowed), .both)
        XCTAssertEqual(LiveWatchCamera.next(after: .both, access: .allowed), .host)
    }

    func testWithoutLocationTheButtonOnlyRecentresOnTheHost() {
        for view in LiveWatchView.allCases {
            XCTAssertEqual(LiveWatchCamera.next(after: view, access: .denied), .host)
            XCTAssertEqual(LiveWatchCamera.next(after: view, access: .notAsked), .host)
        }
    }

    func testOnlyTheFirstTapOnAAsksForLocation() {
        XCTAssertTrue(LiveWatchCamera.needsPermissionPrompt(from: .host, access: .notAsked))
        XCTAssertFalse(LiveWatchCamera.needsPermissionPrompt(from: .host, access: .denied))
        XCTAssertFalse(LiveWatchCamera.needsPermissionPrompt(from: .host, access: .allowed))
        XCTAssertFalse(LiveWatchCamera.needsPermissionPrompt(from: .you, access: .notAsked))
    }

    func testAccessMapsFromTheOS() {
        XCTAssertEqual(LiveWatchLocationAccess(.authorizedWhenInUse), .allowed)
        XCTAssertEqual(LiveWatchLocationAccess(.authorizedAlways), .allowed)
        XCTAssertEqual(LiveWatchLocationAccess(.denied), .denied)
        XCTAssertEqual(LiveWatchLocationAccess(.restricted), .denied)
        XCTAssertEqual(LiveWatchLocationAccess(.notDetermined), .notAsked)
        XCTAssertEqual(LiveWatchView.allCases.map(\.rawValue), ["a", "b", "c"])
    }

    func testScreenReaderLabelNamesTheNextView() {
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .host, access: .allowed, hostName: "Neha", localeCode: "en"),
                       "Show your location")
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .you, access: .allowed, hostName: "Neha", localeCode: "en"),
                       "Show everyone")
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .both, access: .allowed, hostName: "Neha", localeCode: "en"),
                       "Show Neha")
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .both, access: .allowed, hostName: "  ", localeCode: "en"),
                       "Show the person you're watching")
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .host, access: .denied, hostName: "Neha", localeCode: "en"),
                       "Show Neha")
        XCTAssertEqual(LiveWatchCamera.accessibilityLabel(current: .host, access: .notAsked, hostName: nil, localeCode: "de"),
                       "Deinen Standort zeigen")
    }

    func testRegionsFollowOrFit() throws {
        let a = try XCTUnwrap(LiveWatchCamera.region(for: .host, host: host, you: me))
        XCTAssertEqual(a.center.latitude, host.latitude, accuracy: 1e-9)
        let b = try XCTUnwrap(LiveWatchCamera.region(for: .you, host: host, you: me))
        XCTAssertEqual(b.center.latitude, me.latitude, accuracy: 1e-9)
        let c = try XCTUnwrap(LiveWatchCamera.region(for: .both, host: host, you: me))
        for p in [host, me] {
            XCTAssertLessThanOrEqual(abs(p.latitude - c.center.latitude), c.span.latitudeDelta / 2)
            XCTAssertLessThanOrEqual(abs(p.longitude - c.center.longitude), c.span.longitudeDelta / 2)
            // Room for the "You" pill: no point in the outer fifth on either side.
            XCTAssertLessThanOrEqual(abs(p.longitude - c.center.longitude), c.span.longitudeDelta * 0.3)
        }
        XCTAssertNil(LiveWatchCamera.region(for: .you, host: host, you: nil))
        XCTAssertEqual(try XCTUnwrap(LiveWatchCamera.region(for: .both, host: host, you: nil)).center.latitude,
                       host.latitude, accuracy: 1e-9)
    }

    func testGroupViewKeepsRidersWithin3Km() {
        let near = CLLocationCoordinate2D(latitude: me.latitude + 0.018, longitude: me.longitude)  // ~2.0 km
        let far = CLLocationCoordinate2D(latitude: me.latitude + 0.036, longitude: me.longitude)   // ~4.0 km
        XCTAssertEqual(LiveRideGroupCamera.ridersInRange(you: me, riders: [near, far]).count, 1)
        XCTAssertTrue(LiveRideGroupCamera.hasGroupView(you: me, riders: [near, far]))
        XCTAssertFalse(LiveRideGroupCamera.hasGroupView(you: me, riders: [far]))
        XCTAssertFalse(LiveRideGroupCamera.hasGroupView(you: nil, riders: [near]))

        let region = try? XCTUnwrap(LiveRideGroupCamera.groupRegion(you: me, riders: [near, far]))
        XCTAssertNotNil(region)
        if let region {
            XCTAssertLessThanOrEqual(abs(near.latitude - region.center.latitude), region.span.latitudeDelta / 2)
            XCTAssertGreaterThan(abs(far.latitude - region.center.latitude), region.span.latitudeDelta / 2)
        }
    }

    func testNoOneWithin3KmKeepsTheCameraOnYou() {
        let far = CLLocationCoordinate2D(latitude: me.latitude + 0.036, longitude: me.longitude)
        XCTAssertEqual(LiveRideGroupCamera.resolved(.group, you: me, riders: [far]), .you)
        XCTAssertNil(LiveRideGroupCamera.groupRegion(you: me, riders: [far]))
        let near = CLLocationCoordinate2D(latitude: me.latitude + 0.005, longitude: me.longitude)
        XCTAssertEqual(LiveRideGroupCamera.resolved(.group, you: me, riders: [near]), .group)
        XCTAssertEqual(LiveRideGroupView.you.other, .group)
        XCTAssertEqual(LiveRideGroupCamera.switchInterval, 5)
    }

    func testGroupButtonLabels() {
        XCTAssertEqual(LiveRideGroupCamera.accessibilityLabel(current: .you, localeCode: "en"), "Show the group")
        XCTAssertEqual(LiveRideGroupCamera.accessibilityLabel(current: .group, localeCode: "en"), "Show your location")
    }

    func testWatchLocateTelemetryCarriesOnlyTheViewAndPermission() {
        let event = LiveRideTelemetry.watchLocate(view: .you, access: .allowed)
        XCTAssertEqual(event.name, "live_watch_locate")
        XCTAssertEqual(event.properties, ["view": "b", "permission": "granted"])
        XCTAssertEqual(LiveRideTelemetry.watchLocate(view: .host, access: .denied).properties,
                       ["view": "a", "permission": "denied"])
    }

    func testStringsInEveryLanguage() {
        let keys = ["liveWatchLocationOff", "liveWatchLocationNote", "liveWatchLocateYou", "liveWatchLocateEveryone",
                    "liveWatchLocateHost", "liveWatchLocateHostNoName", "liveRideShowGroup"]
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            for key in keys {
                XCTAssertNotEqual(LocalizationHelper.localized(key, localeCode: code), key, "\(key) missing in \(code)")
            }
        }
        XCTAssertEqual(LocalizationHelper.localized("liveWatchLocationOff", localeCode: "en"),
                       "Turn on location to see yourself on the map")
    }
}
