import XCTest
@testable import track_me_ios

/// TASK-470 (iOS): Classic Home's tab bar (SCOPE_1.9.8 §6, §14).
final class ClassicHomeLayoutTests: XCTestCase {
    func testFlagOffKeepsTodaysFourTabsExactly() {
        XCTAssertFalse(ClassicHomeLayout.isOn(homeWorldFlagOn: false, forced: nil))
        XCTAssertEqual(ClassicHomeLayout.tabs(layoutOn: false, liveRideOn: false), [.home, .history, .community, .settings])
        XCTAssertEqual(ClassicHomeLayout.tabs(layoutOn: false, liveRideOn: true), [.home, .history, .community, .settings],
                       "Live ride alone doesn't reshape today's tab bar")
        XCTAssertEqual(ClassicHomeLayout.settingsTabTitleKey(layoutOn: false), "Settings")
        XCTAssertEqual(ClassicHomeLayout.settingsTabIcon(layoutOn: false), "gearshape.fill")
    }

    func testClassicCallsTheSettingsTabYou() {
        XCTAssertTrue(ClassicHomeLayout.isOn(homeWorldFlagOn: true, forced: nil))
        XCTAssertTrue(ClassicHomeLayout.isOn(homeWorldFlagOn: false, forced: .classic), "QA's debug force")
        XCTAssertEqual(ClassicHomeLayout.settingsTabTitleKey(layoutOn: true), "You")
        XCTAssertEqual(ClassicHomeLayout.settingsTabIcon(layoutOn: true), "person.fill")
    }

    func testCommunityGoesOnlyWithLiveRideOnToo() {
        XCTAssertEqual(ClassicHomeLayout.tabs(layoutOn: true, liveRideOn: false), [.home, .history, .community, .settings],
                       "§14: with rx_live_ride off, Classic keeps today's Community tab")
        XCTAssertEqual(ClassicHomeLayout.tabs(layoutOn: true, liveRideOn: true), [.home, .history, .settings])
    }

    func testAGoneTabSendsThePersonHome() {
        let classic = ClassicHomeLayout.tabs(layoutOn: true, liveRideOn: true)
        XCTAssertEqual(ClassicHomeLayout.reachable(.community, in: classic), .home)
        XCTAssertEqual(ClassicHomeLayout.reachable(.settings, in: classic), .settings)
    }

    func testYouIsTranslatedInEveryAppLanguage() {
        for language in ["de", "es", "fr", "hi", "ja", "zh-Hans"] {
            guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else {
                XCTFail("no \(language).lproj in the app"); continue
            }
            let you = bundle.localizedString(forKey: "You", value: "<missing>", table: nil)
            XCTAssertNotEqual(you, "<missing>", language)
            XCTAssertNotEqual(you, "You", "\(language) falls back to English")
        }
    }
}
