import XCTest
@testable import track_me_ios

/// TASK-456/461: which Home shows, and the flag that gates the toggle (SCOPE_1.9.8 §6).
@MainActor
final class HomeViewChoiceTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "home-view-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testFlagIsFailClosedAndOnTheAllowlist() {
        XCTAssertEqual(FeatureFlag.rxHomeWorld.key, "rx_home_world")
        XCTAssertFalse(FeatureFlag.rxHomeWorld.bakedInDefault)
        let parsed = FeatureFlagsManager.parsePayload(["rx_home_world": "yes"])
        XCTAssertEqual(parsed[.rxHomeWorld], false, "only a real boolean turns it on")
    }

    func testFlagOffShowsClassicAndHidesTheToggle() {
        XCTAssertEqual(HomeViewChoice.effective(flagOn: false, forced: nil, stored: .gamified), .classic)
        XCTAssertFalse(HomeViewChoice.showsToggle(flagOn: false, forced: nil))
    }

    func testFlagOnShowsTheRememberedChoiceElseTheDefault() {
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: nil, stored: .gamified), .gamified)
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: nil, stored: .classic, defaultView: .gamified), .classic)
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: nil, stored: nil, defaultView: .gamified), .gamified)
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: nil, stored: nil), .classic,
                       "Classic until shvm confirms the default (§6)")
        XCTAssertTrue(HomeViewChoice.showsToggle(flagOn: true, forced: nil))
    }

    func testDebugForceWinsEvenWithTheFlagOff() {
        XCTAssertEqual(HomeViewChoice.effective(flagOn: false, forced: .gamified, stored: nil), .gamified)
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: .classic, stored: .gamified), .classic)
        XCTAssertFalse(HomeViewChoice.showsToggle(flagOn: true, forced: .gamified))
    }

    func testChoiceIsRememberedOnTheDevice() {
        let store = HomeViewStore(defaults: defaults)
        XCTAssertNil(store.stored)
        store.remember(.gamified)
        XCTAssertEqual(HomeViewStore(defaults: defaults).stored, .gamified)
        defaults.set("tabs", forKey: HomeViewStore.choiceKey)
        XCTAssertNil(HomeViewStore(defaults: defaults).stored, "an unknown value is ignored")
    }

    func testForceIsReadInDebugBuildsOnly() {
        defaults.set("gamified", forKey: HomeViewStore.forceKey)
        #if DEBUG
        XCTAssertEqual(HomeViewStore(defaults: defaults).forced, .gamified)
        #else
        XCTAssertNil(HomeViewStore(defaults: defaults).forced)
        #endif
    }

    func testToggleTitlesFollowShvmsNaming() {
        XCTAssertEqual(HomeViewToggle.title(for: .classic), "2026")
        XCTAssertEqual(HomeViewToggle.title(for: .gamified), "2027")
    }
}
