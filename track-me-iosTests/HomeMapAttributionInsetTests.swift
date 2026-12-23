import XCTest
@testable import track_me_ios

/// TASK-446: Apple's Maps logo and Legal link must stay visible above the Home ride HUD.
final class HomeMapAttributionInsetTests: XCTestCase {
    func testActiveRideInsetsTheMapByTheHUDHeight() {
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .activeTrackingMap, bottomChromeHeight: 164), 164)
    }

    func testExplicitGroupMapInsetsTheMapByTheControlsHeight() {
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .explicitGroupMap, bottomChromeHeight: 120), 120)
    }

    func testIdleDashboardIsLeftForTheProductDecision() {
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .idleDashboard, bottomChromeHeight: 164), 0)
    }

    func testBadMeasurementsNeverProduceANegativeOrInfiniteInset() {
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .activeTrackingMap, bottomChromeHeight: -3), 0)
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .activeTrackingMap, bottomChromeHeight: .infinity), 0)
        XCTAssertEqual(HomeMapAttributionInset.bottom(mode: .activeTrackingMap, bottomChromeHeight: .nan), 0)
    }
}

/// TASK-446 option A: idle Home keeps its faded look with a scrim over a full-strength map, clear
/// over a strip at the bottom so Apple's Maps logo and Legal link are never faded or covered.
final class HomeIdleBackdropTests: XCTestCase {
    private let mapHeight: CGFloat = 760

    func testApplesMarkFitsInsideTheClearStrip() {
        // Apple's mark sits ~11 pt from the bottom and is ~16 pt tall (ShareCardBackdrop).
        XCTAssertLessThanOrEqual(11 + 16, HomeIdleBackdrop.attributionStrip)
    }

    func testTheMapShowsAtAboutTenPercentAboveTheStrip() {
        let stops = HomeIdleBackdrop.stops(height: mapHeight)
        XCTAssertEqual(stops[0].location, 0)
        XCTAssertEqual(stops[0].opacity, 0.9)
        XCTAssertEqual(stops[1].opacity, 0.9)
    }

    func testTheScrimIsFullyClearOverTheBottom32Points() throws {
        let stops = HomeIdleBackdrop.stops(height: mapHeight)
        let clearFrom = try XCTUnwrap(stops.first { $0.opacity == 0 }).location
        XCTAssertEqual(clearFrom * mapHeight, mapHeight - 32, accuracy: 0.5)
        XCTAssertTrue(stops.filter { $0.location >= clearFrom }.allSatisfy { $0.opacity == 0 })
        XCTAssertEqual(stops.last?.location, 1)
    }

    func testStopsRunTopToBottomAtAnyHeight() {
        for height: CGFloat in [1, 20, 60, mapHeight, 3000] {
            let locations = HomeIdleBackdrop.stops(height: height).map(\.location)
            XCTAssertEqual(locations, locations.sorted(), "\(height)")
            XCTAssertTrue(locations.allSatisfy { (0...1).contains($0) }, "\(height)")
        }
    }

    func testAMapNotLaidOutYetGetsAPlainScrim() {
        let stops = HomeIdleBackdrop.stops(height: 0)
        XCTAssertEqual(stops.map(\.opacity), [0.9, 0.9])
    }
}
