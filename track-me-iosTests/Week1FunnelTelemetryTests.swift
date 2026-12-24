import CoreLocation
import XCTest
@testable import track_me_ios

final class Week1FunnelTelemetryTests: XCTestCase {
    private var captured: [(String, [String: Any])] = []
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        captured = []
        testDefaults = UserDefaults(suiteName: "Week1FunnelTelemetryTests")!
        testDefaults.removePersistentDomain(forName: "Week1FunnelTelemetryTests")
        TelemetryManager.shared.resetFunnelTestState(defaults: testDefaults)
        TelemetryManager.shared.funnelCaptureSinkForTests = { [weak self] name, props in
            self?.captured.append((name, props))
        }
        TelemetryManager.shared.funnelEnabledOverrideForTests = true
    }

    override func tearDown() {
        TelemetryManager.shared.resetFunnelTestState(defaults: testDefaults)
        testDefaults.removePersistentDomain(forName: "Week1FunnelTelemetryTests")
        super.tearDown()
    }

    func testWaitBucketsMatchScopeBoundaries() {
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: -50).rawValue, "lt5s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 0).rawValue, "lt5s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 4_999).rawValue, "lt5s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 5_000).rawValue, "5_15s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 14_999).rawValue, "5_15s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 15_000).rawValue, "15_30s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 29_999).rawValue, "15_30s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 30_000).rawValue, "30_60s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 59_999).rawValue, "30_60s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 60_000).rawValue, "gt60s")
        XCTAssertEqual(Week1FunnelTelemetry.WaitBucket.from(millis: 180_000).rawValue, "gt60s")
    }

    func testAccuracyBucketsMatchScopeBoundaries() {
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 0).rawValue, "le10m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 10).rawValue, "le10m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 10.1).rawValue, "10_30m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 30).rawValue, "10_30m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 30.1).rawValue, "30_100m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 100).rawValue, "30_100m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: 100.1).rawValue, "gt100m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: -1).rawValue, "gt100m")
        XCTAssertEqual(Week1FunnelTelemetry.AccuracyBucket.from(meters: .nan).rawValue, "gt100m")
    }

    func testLocationPermissionClassification() {
        XCTAssertNil(
            Week1FunnelTelemetry.classifyLocationPermission(
                status: .notDetermined,
                accuracy: .fullAccuracy,
                hasAskedAlways: false
            )
        )

        let whenInUsePrecise = Week1FunnelTelemetry.classifyLocationPermission(
            status: .authorizedWhenInUse,
            accuracy: .fullAccuracy,
            hasAskedAlways: false
        )
        XCTAssertEqual(whenInUsePrecise?.result, .precise)
        XCTAssertEqual(whenInUsePrecise?.background, .notAsked)

        let whenInUseAlwaysDenied = Week1FunnelTelemetry.classifyLocationPermission(
            status: .authorizedWhenInUse,
            accuracy: .reducedAccuracy,
            hasAskedAlways: true
        )
        XCTAssertEqual(whenInUseAlwaysDenied?.result, .approximate)
        XCTAssertEqual(whenInUseAlwaysDenied?.background, .denied)

        let alwaysPrecise = Week1FunnelTelemetry.classifyLocationPermission(
            status: .authorizedAlways,
            accuracy: .fullAccuracy,
            hasAskedAlways: true
        )
        XCTAssertEqual(alwaysPrecise?.result, .precise)
        XCTAssertEqual(alwaysPrecise?.background, .granted)

        let denied = Week1FunnelTelemetry.classifyLocationPermission(
            status: .denied,
            accuracy: .reducedAccuracy,
            hasAskedAlways: false
        )
        XCTAssertEqual(denied?.result, .deniedPermanently)
        XCTAssertEqual(denied?.background, .notAsked)
    }

    private func alwaysDecision(
        awaiting: Bool = true,
        active: Bool = true,
        onboardingFinished: Bool = true,
        status: CLAuthorizationStatus = .authorizedWhenInUse
    ) -> Week1FunnelTelemetry.PendingAlwaysDialogDecision {
        Week1FunnelTelemetry.pendingAlwaysDialogDecision(
            awaitingAlwaysDialog: awaiting,
            appIsActive: active,
            isOnboardingFinished: onboardingFinished,
            status: status,
            accuracy: .fullAccuracy,
            hasAskedAlways: true
        )
    }

    func testKeepOnlyWhileUsingIsReportedOnceTheAppIsActiveAgain() {
        XCTAssertEqual(alwaysDecision(), .resolve(.init(
            result: .precise, background: .denied, surface: .start, stateKey: "precise|denied"
        )))
    }

    func testNothingIsReportedWhileAPromptIsStillOnScreen() {
        // A didBecomeActive from the While Using prompt can land after the Always request. The
        // Always prompt then holds the app inactive: no answer yet, so keep waiting.
        XCTAssertEqual(alwaysDecision(active: false), .none)
    }

    func testNothingIsReportedWhenTheDelegateAlreadyReportedTheAnswer() {
        // "Change to Always Allow" calls the delegate, which reports and clears the flag first.
        XCTAssertEqual(alwaysDecision(awaiting: false, status: .authorizedAlways), .none)
    }

    func testAPendingPromptIsClearedSilentlyBeforeOnboardingFinishes() {
        XCTAssertEqual(alwaysDecision(onboardingFinished: false), .resolve(nil))
    }

    func testOnboardingStepViewedFiresOncePerStepAndOnlyAllowedKeys() {
        TelemetryManager.shared.trackOnboardingStepViewed(step: "welcome", stepIndex: 0, defaults: testDefaults)
        TelemetryManager.shared.trackOnboardingStepViewed(step: "welcome", stepIndex: 0, defaults: testDefaults)
        TelemetryManager.shared.trackOnboardingStepViewed(step: "tour", stepIndex: 1, defaults: testDefaults)
        TelemetryManager.shared.trackOnboardingStepViewed(step: "setup", stepIndex: 2, defaults: testDefaults)

        XCTAssertEqual(captured.count, 3)
        XCTAssertEqual(captured[0].0, "onboarding_step_viewed")
        XCTAssertEqual(Set(captured[0].1.keys), ["step", "step_index"])
        XCTAssertEqual(captured[0].1["step"] as? String, "welcome")
        XCTAssertEqual(captured[0].1["step_index"] as? Int, 0)
        XCTAssertEqual(captured[1].1["step"] as? String, "tour")
        XCTAssertEqual(captured[1].1["step_index"] as? Int, 1)
        XCTAssertEqual(captured[2].1["step"] as? String, "setup")
        XCTAssertEqual(captured[2].1["step_index"] as? Int, 2)
    }

    func testAllFiveFunnelEventsEmitExactNamesAndAllowedKeysOnly() {
        TelemetryManager.shared.trackOnboardingStepViewed(step: "welcome", stepIndex: 0, defaults: testDefaults)
        TelemetryManager.shared.trackLocationPermissionResult(
            result: .precise,
            background: .notAsked,
            surface: .onboarding
        )
        TelemetryManager.shared.trackNotificationPermissionResult(result: .granted, surface: .start)
        TelemetryManager.shared.trackRideFirstFix(waitMillis: 4_200, accuracyMeters: 8.5, isFirstRide: true)
        TelemetryManager.shared.trackRideNoFix(waitedMillis: 31_000, isFirstRide: false)

        XCTAssertEqual(
            captured.map(\.0),
            [
                "onboarding_step_viewed",
                "location_permission_result",
                "notification_permission_result",
                "ride_first_fix",
                "ride_no_fix"
            ]
        )

        XCTAssertEqual(Set(captured[0].1.keys), ["step", "step_index"])
        XCTAssertEqual(Set(captured[1].1.keys), ["result", "background", "surface"])
        XCTAssertEqual(captured[1].1["result"] as? String, "precise")
        XCTAssertEqual(captured[1].1["background"] as? String, "not_asked")
        XCTAssertEqual(captured[1].1["surface"] as? String, "onboarding")

        XCTAssertEqual(Set(captured[2].1.keys), ["result", "surface"])
        XCTAssertEqual(captured[2].1["result"] as? String, "granted")
        XCTAssertEqual(captured[2].1["surface"] as? String, "start")

        XCTAssertEqual(Set(captured[3].1.keys), ["wait_bucket", "accuracy_bucket", "is_first_ride"])
        XCTAssertEqual(captured[3].1["wait_bucket"] as? String, "lt5s")
        XCTAssertEqual(captured[3].1["accuracy_bucket"] as? String, "le10m")
        XCTAssertEqual(captured[3].1["is_first_ride"] as? Bool, true)

        XCTAssertEqual(Set(captured[4].1.keys), ["waited_bucket", "is_first_ride"])
        XCTAssertEqual(captured[4].1["waited_bucket"] as? String, "30_60s")
        XCTAssertEqual(captured[4].1["is_first_ride"] as? Bool, false)
    }

    func testAllFiveFunnelEventsRespectTelemetryOptOut() {
        TelemetryManager.shared.funnelEnabledOverrideForTests = false

        TelemetryManager.shared.trackOnboardingStepViewed(step: "welcome", stepIndex: 0, defaults: testDefaults)
        TelemetryManager.shared.trackLocationPermissionResult(
            result: .denied,
            background: .notAsked,
            surface: .start
        )
        TelemetryManager.shared.trackNotificationPermissionResult(result: .denied, surface: .start)
        TelemetryManager.shared.trackRideFirstFix(waitMillis: 1_000, accuracyMeters: 5, isFirstRide: true)
        TelemetryManager.shared.trackRideNoFix(waitedMillis: 10_000, isFirstRide: true)

        XCTAssertTrue(captured.isEmpty)
    }
}
