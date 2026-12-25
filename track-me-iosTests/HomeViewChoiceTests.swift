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
                       "with no draw recorded, Classic")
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

    // MARK: TASK-461 cohort and assignment

    func testCohortIsNewOnlyForAFreshInstall() {
        XCTAssertEqual(HomeViewChoice.cohort(onboarding: .pending, previousVersion: nil, currentVersion: "1.9.8"), .new)
        XCTAssertEqual(HomeViewChoice.cohort(onboarding: .pending, previousVersion: "1.9.8", currentVersion: "1.9.8"), .new,
                       "a 1.9.8 install that hasn't finished onboarding")
        XCTAssertEqual(HomeViewChoice.cohort(onboarding: .legacy, previousVersion: nil, currentVersion: "1.9.8"), .existing)
        XCTAssertEqual(HomeViewChoice.cohort(onboarding: .done, previousVersion: "1.9.7", currentVersion: "1.9.8"), .existing)
        XCTAssertEqual(HomeViewChoice.cohort(onboarding: .pending, previousVersion: "1.9.7", currentVersion: "1.9.8"), .existing,
                       "installed earlier, never finished onboarding")
    }

    func testTheCohortAndItsDrawAreRecordedOnceForTheLifeOfTheInstall() {
        let store = HomeViewStore(defaults: defaults)
        XCTAssertEqual(store.recordCohortIfNeeded(onboarding: .pending, previousVersion: nil, currentVersion: "1.9.8",
                                                  drawsGamified: { true }), .new)
        XCTAssertEqual(store.assignedDefault, .gamified)
        // Later launches change nothing, whatever onboarding or the coin says by then.
        XCTAssertEqual(store.recordCohortIfNeeded(onboarding: .done, previousVersion: "1.9.8", currentVersion: "1.9.9",
                                                  drawsGamified: { false }), .new)
        XCTAssertEqual(HomeViewStore(defaults: defaults).assignedDefault, .gamified)
        XCTAssertEqual(HomeViewStore(defaults: defaults).cohort, .new)
    }

    func testExistingUsersDrawClassicAndNewInstallsDrawEitherView() {
        XCTAssertEqual(HomeViewChoice.drawDefault(cohort: .existing, drawsGamified: { true }), .classic)
        XCTAssertEqual(HomeViewChoice.drawDefault(cohort: .new, drawsGamified: { true }), .gamified)
        XCTAssertEqual(HomeViewChoice.drawDefault(cohort: .new, drawsGamified: { false }), .classic)
        let draws = (0..<400).map { _ in HomeViewChoice.drawDefault(cohort: .new, drawsGamified: { Bool.random() }) }
        let gamified = draws.filter { $0 == .gamified }.count
        XCTAssertTrue((120...280).contains(gamified), "about half: \(gamified) of 400")
    }

    func testTheDrawIsTheDefaultNowThatShvmConfirmedIt() {
        XCTAssertTrue(HomeViewChoice.assignmentPolicyConfirmed, "shvm, 25 Dec 06:30 (§12.7)")
        XCTAssertEqual(HomeViewChoice.defaultView(assigned: .gamified), .gamified)
        XCTAssertEqual(HomeViewChoice.defaultView(assigned: .classic), .classic)
        XCTAssertEqual(HomeViewChoice.defaultView(assigned: nil), .classic)
        XCTAssertEqual(HomeViewChoice.defaultView(assigned: .gamified, policyConfirmed: false), .classic,
                       "turning the policy off puts everyone on Classic again")
    }

    func testANewInstallThatDrew2027OpensOnItAndReportsItOnce() {
        let store = HomeViewStore(defaults: defaults)
        store.recordCohortIfNeeded(onboarding: .pending, previousVersion: nil, currentVersion: "1.9.8", drawsGamified: { true })
        let view = HomeViewChoice.effective(flagOn: true, forced: nil, stored: store.stored,
                                            defaultView: HomeViewChoice.defaultView(assigned: store.assignedDefault))
        XCTAssertEqual(view, .gamified)
        XCTAssertEqual(store.pendingAssignment(flagOn: true, policyConfirmed: HomeViewChoice.assignmentPolicyConfirmed)?.properties,
                       ["name": "home_view", "default": "gamified", "cohort": "new"])
        XCTAssertEqual(HomeViewChoice.effective(flagOn: false, forced: nil, stored: store.stored,
                                                defaultView: HomeViewChoice.defaultView(assigned: store.assignedDefault)),
                       .classic, "the flag off still shows Classic")
    }

    func testAnExistingUserOpensOnClassic() {
        let store = HomeViewStore(defaults: defaults)
        store.recordCohortIfNeeded(onboarding: .done, previousVersion: "1.9.7", currentVersion: "1.9.8", drawsGamified: { true })
        XCTAssertEqual(HomeViewChoice.defaultView(assigned: store.assignedDefault), .classic)
    }

    func testAssignmentIsReportedOnceAndOnlyWhenItIsReallyTheDefault() {
        let store = HomeViewStore(defaults: defaults)
        store.recordCohortIfNeeded(onboarding: .pending, previousVersion: nil, currentVersion: "1.9.8", drawsGamified: { true })
        var sent: [HomeViewTelemetryEvent] = []
        XCTAssertFalse(store.deliverAssignment(flagOn: true, policyConfirmed: false) { sent.append($0); return true })
        XCTAssertFalse(store.deliverAssignment(flagOn: false, policyConfirmed: true) { sent.append($0); return true },
                       "not before the flag")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(store.deliverAssignment(flagOn: true, policyConfirmed: true) { sent.append($0); return true },
                      "a late flag still reports it")
        XCTAssertEqual(sent, [HomeViewTelemetryEvent(name: "experiment_assigned",
                                                     properties: ["name": "home_view", "default": "gamified", "cohort": "new"])])
        XCTAssertFalse(store.deliverAssignment(flagOn: true, policyConfirmed: true) { sent.append($0); return true })
        XCTAssertEqual(sent.count, 1, "once per install")
    }

    /// Codex, #61 review: analytics off held the event back but marked it sent, so the install's
    /// assignment was lost for good.
    func testAnAssignmentHeldBackByAnalyticsOffIsSentOnceItIsAllowed() {
        let store = HomeViewStore(defaults: defaults)
        store.recordCohortIfNeeded(onboarding: .done, previousVersion: "1.9.7", currentVersion: "1.9.8", drawsGamified: { true })
        var sent: [HomeViewTelemetryEvent] = []
        XCTAssertFalse(store.deliverAssignment(flagOn: true, policyConfirmed: true) { _ in false }, "opted out")
        XCTAssertNotNil(store.pendingAssignment(flagOn: true, policyConfirmed: true), "still due")
        XCTAssertTrue(store.deliverAssignment(flagOn: true, policyConfirmed: true) { sent.append($0); return true })
        XCTAssertEqual(sent.map(\.properties), [["name": "home_view", "default": "classic", "cohort": "existing"]])
        XCTAssertNil(store.pendingAssignment(flagOn: true, policyConfirmed: true))
    }

    func testHomeViewEventsUseTheCodeNamesAndBuckets() {
        XCTAssertEqual(HomeViewTelemetry.shown(.gamified, source: .toggle).properties, ["view": "gamified", "source": "toggle"])
        XCTAssertEqual(HomeViewTelemetry.switched(from: .classic, to: .gamified),
                       HomeViewTelemetryEvent(name: "home_view_switched", properties: ["from": "classic", "to": "gamified"]))
        XCTAssertEqual(HomeViewTelemetry.session(.classic, seconds: 45).properties, ["view": "classic", "seconds": "30_120"])
        XCTAssertEqual([0, 9.9, 10, 29.9, 30, 119.9, 120, 4000].map(HomeViewTelemetry.sessionBucket),
                       ["lt10", "lt10", "10_30", "10_30", "30_120", "30_120", "gt120", "gt120"], "Android's 120 s boundary")
    }

    func testLaunchReportsTheViewAndTheAssignmentOnlyWithTheFlagOn() {
        let assignment = HomeViewTelemetry.experimentAssigned(defaultView: .gamified, cohort: .new)
        XCTAssertEqual(HomeViewTelemetry.atLaunch(.gamified, flagOn: false, assignment: assignment), [])
        XCTAssertEqual(HomeViewTelemetry.atLaunch(.classic, flagOn: true, assignment: nil).map(\.name), ["home_view_shown"])
        XCTAssertEqual(HomeViewTelemetry.atLaunch(.gamified, flagOn: true, assignment: assignment),
                       [assignment, HomeViewTelemetry.shown(.gamified, source: .launch)])
    }

    func testOnlyARealSwitchWithTheFlagOnReportsASwitch() {
        XCTAssertEqual(HomeViewTelemetry.toggled(from: .classic, to: .gamified, flagOn: true),
                       [HomeViewTelemetry.switched(from: .classic, to: .gamified),
                        HomeViewTelemetry.shown(.gamified, source: .toggle)])
        XCTAssertEqual(HomeViewTelemetry.toggled(from: .classic, to: .classic, flagOn: true), [])
        XCTAssertEqual(HomeViewTelemetry.toggled(from: .gamified, to: .classic, flagOn: false), [])
    }

    // MARK: home_view_session

    func testAVisitIsTheIdleHomeInTheForegroundWithTheFlagOn() {
        XCTAssertEqual(HomeViewVisitClock.visibleView(.gamified, onHomeTab: true, appActive: true, recording: false, flagOn: true), .gamified)
        XCTAssertNil(HomeViewVisitClock.visibleView(.gamified, onHomeTab: false, appActive: true, recording: false, flagOn: true), "History or Settings")
        XCTAssertNil(HomeViewVisitClock.visibleView(.classic, onHomeTab: true, appActive: false, recording: false, flagOn: true), "background")
        XCTAssertNil(HomeViewVisitClock.visibleView(.classic, onHomeTab: true, appActive: true, recording: true, flagOn: true), "a ride")
        XCTAssertNil(HomeViewVisitClock.visibleView(.classic, onHomeTab: true, appActive: true, recording: false, flagOn: false))
    }

    func testAVisitReportsItsViewAndBucketWhenItEnds() {
        var clock = HomeViewVisitClock()
        XCTAssertNil(clock.update(visibleView: .classic, now: 100))
        XCTAssertNil(clock.update(visibleView: .classic, now: 130), "the same visit carries on")
        XCTAssertEqual(clock.update(visibleView: nil, now: 145),
                       HomeViewTelemetryEvent(name: "home_view_session", properties: ["view": "classic", "seconds": "30_120"]))
        XCTAssertNil(clock.current)
        XCTAssertNil(clock.update(visibleView: nil, now: 200), "no visit, nothing to end")
    }

    func testSwitchingViewsEndsOneVisitAndStartsTheNext() {
        var clock = HomeViewVisitClock()
        _ = clock.update(visibleView: .classic, now: 0)
        XCTAssertEqual(clock.update(visibleView: .gamified, now: 8)?.properties, ["view": "classic", "seconds": "lt10"])
        XCTAssertEqual(clock.current, HomeViewVisitClock.Visit(view: .gamified, since: 8))
        XCTAssertEqual(clock.update(visibleView: nil, now: 300)?.properties, ["view": "gamified", "seconds": "gt120"])
    }

    /// Codex, #61 review: pick 2027, the flag goes off (Classic shows), then on again: 2027 is back.
    func testOnlyAPersonsSwitchIsRememberedSoAFlagRoundTripKeepsTheirView() {
        let store = HomeViewStore(defaults: defaults)
        HomeViewChoice.personSwitched(to: .gamified, store: store)
        XCTAssertEqual(HomeViewChoice.effective(flagOn: false, forced: nil, stored: store.stored), .classic)
        XCTAssertEqual(store.stored, .gamified, "showing Classic for the kill switch writes nothing")
        XCTAssertEqual(HomeViewChoice.effective(flagOn: true, forced: nil, stored: store.stored,
                                                defaultView: HomeViewChoice.defaultView(assigned: .classic)), .gamified)
        HomeViewChoice.personSwitched(to: .classic, store: store)
        XCTAssertEqual(store.stored, .classic, "a person's own switch back is remembered")
    }

    func testEveryWorldHudButtonOnHomeHasADestination() {
        var opened: [String] = []
        let actions = WorldHudActions.home(openProgress: { opened.append("progress") },
                                           openHistory: { opened.append("history") },
                                           openSettings: { opened.append("settings") })
        actions.openProgress()
        actions.openWeek()
        actions.openHistory()
        actions.openSettings()
        XCTAssertEqual(opened, ["progress", "history", "history", "settings"],
                       "level → progress, This week and Last trip → History, gear → Settings")
    }
}
