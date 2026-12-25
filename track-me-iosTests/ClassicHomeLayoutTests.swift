import XCTest
@testable import track_me_ios

/// TASK-470 (iOS): Classic Home's tab bar and bidirectional weekly goal store (SCOPE_1.9.8 §6, §14).
@MainActor
final class ClassicHomeLayoutTests: XCTestCase {
    func testFlagOffKeepsTodaysFourTabsExactly() {
        XCTAssertFalse(ClassicHomeLayout.isOn(homeWorldFlagOn: false, forced: nil))
        XCTAssertEqual(ClassicHomeLayout.tabs(liveRideOn: false), [.home, .history, .community, .settings])
        XCTAssertEqual(ClassicHomeLayout.settingsTabTitleKey(layoutOn: false), "Settings")
        XCTAssertEqual(ClassicHomeLayout.settingsTabIcon(layoutOn: false), "gearshape.fill")
    }

    func testClassicCallsTheSettingsTabYou() {
        XCTAssertTrue(ClassicHomeLayout.isOn(homeWorldFlagOn: true, forced: nil))
        XCTAssertTrue(ClassicHomeLayout.isOn(homeWorldFlagOn: false, forced: .classic), "QA's debug force")
        XCTAssertEqual(ClassicHomeLayout.settingsTabTitleKey(layoutOn: true), "You")
        XCTAssertEqual(ClassicHomeLayout.settingsTabIcon(layoutOn: true), "person.fill")
    }

    func testCommunityGoesWithLiveRideInEitherLayout() {
        XCTAssertEqual(ClassicHomeLayout.tabs(liveRideOn: false), [.home, .history, .community, .settings],
                       "§14: with rx_live_ride off, Classic keeps today's Community tab")
        XCTAssertEqual(ClassicHomeLayout.tabs(liveRideOn: true), [.home, .history, .settings],
                       "§14: behind the same flag, as Android #88's tab bar")
    }

    func testAGoneTabSendsThePersonHome() {
        let classic = ClassicHomeLayout.tabs(liveRideOn: true)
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

    func testWeeklyGoalSyncsBidirectionallyBetweenClassicAndWorldModels() throws {
        let suiteName = "test.classic.home.goal.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let catalog = try WorldCatalog.bundled()
        let monday = Date(timeIntervalSince1970: 1_766_275_200) // Dec 21, 2026
        let week = WorldWeekNumbers(trips: 2, distanceMeters: 10_000, activeMillis: 3_600_000)

        var notifications = 0
        let token = NotificationCenter.default.addObserver(
            forName: ClassicHomeLayout.didChangeWeeklyGoalNotification,
            object: defaults,
            queue: nil
        ) { _ in notifications += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        // 1. World (2027) writes goal=5 -> Classic reads 5 and shows 2/5.
        ClassicHomeLayout.saveWeeklyGoal(5, defaults: defaults)
        let goalForClassic = ClassicHomeLayout.readWeeklyGoal(defaults: defaults)
        XCTAssertEqual(goalForClassic, 5)
        let classic = ClassicHomeCards.make(
            gamificationMillis: 0, week: week, weekStart: monday, weekGoal: goalForClassic,
            hasLastTrip: false, recapReady: false, liveRideOn: false, unit: .metric, catalog: catalog, localeCode: "en"
        )
        XCTAssertEqual(classic.thisWeek.ringText, "2/5")

        // 2. Classic (2026) updates goal=6 -> World (2027) reads 6 and shows 2/6.
        ClassicHomeLayout.saveWeeklyGoal(6, defaults: defaults)
        let goalForWorld = ClassicHomeLayout.readWeeklyGoal(defaults: defaults)
        let world = WorldHomeModel.make(
            gamificationMillis: 0, week: week, weekGoal: goalForWorld, lastTrip: nil,
            unit: .metric, catalog: catalog, localeCode: "en"
        )
        XCTAssertEqual(world.content.weekGoal, 6)
        XCTAssertEqual(world.content.weekRingText, "2/6")
        XCTAssertEqual(notifications, 2)
    }
}
