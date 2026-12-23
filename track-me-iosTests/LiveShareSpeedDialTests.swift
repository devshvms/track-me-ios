import XCTest
@testable import track_me_ios

/// TASK-428: the Live Share speed-dial behind `rx_live_controls_v2`, the twin of Android's
/// `LiveShareSpeedDialTest`.
final class LiveShareSpeedDialTests: XCTestCase {

    func testStopIsDrawnFarthestFromTheThumb() {
        // The stack sits above the button, so the first row drawn is the farthest one.
        XCTAssertEqual(LiveShareSpeedDialAction.visualOrder, [.stop, .copy, .share])
        XCTAssertEqual(LiveShareSpeedDialAction.visualOrder.filter(\.isDestructive), [.stop])
    }

    func testScreenReadersGoStatusShareCopyStop() {
        // SwiftUI reads higher sort priorities first.
        let read = LiveShareSpeedDialAction.allCases
            .sorted { $0.accessibilitySortPriority > $1.accessibilitySortPriority }
        XCTAssertEqual(read, [.share, .copy, .stop])
        XCTAssertTrue(LiveShareSpeedDialAction.allCases.allSatisfy {
            LiveShareSpeedDialAction.statusSortPriority > $0.accessibilitySortPriority
        })
    }

    func testEveryActionAppearsOnceInEachOrder() {
        XCTAssertEqual(Set(LiveShareSpeedDialAction.visualOrder), Set(LiveShareSpeedDialAction.allCases))
        XCTAssertEqual(LiveShareSpeedDialAction.visualOrder.count, LiveShareSpeedDialAction.allCases.count)
        XCTAssertEqual(LiveShareSpeedDialAction.readingOrder.count, LiveShareSpeedDialAction.allCases.count)
    }

    func testLabelsAreTheShippedStrings() {
        // No new strings: the speed-dial reuses the drawer's existing keys.
        XCTAssertEqual(LiveShareSpeedDialAction.allCases.map(\.labelKey), ["Share link", "Copy link", "Stop sharing"])
    }

    func testTheSpeedDialIsOffUntilItsFlagIsSwitchedOn() {
        XCTAssertFalse(FeatureFlag.rxLiveControlsV2.bakedInDefault)
    }
}
