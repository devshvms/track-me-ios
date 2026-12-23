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
