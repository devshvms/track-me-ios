import CoreLocation
import Foundation

/// TASK-445 (SCOPE_1.9.7 C2 step 2) — Cross-platform week-1 onboarding, permission, and first-fix
/// funnel contract.
///
/// Event names, property keys, and enum/bucket values match Android's `Week1FunnelTelemetry.kt`.
/// Properties carry enums, booleans, and coarse buckets only: zero PII, zero coordinates, zero
/// place names.
nonisolated enum Week1FunnelTelemetry {
    static let eventOnboardingStepViewed = "onboarding_step_viewed"
    static let eventLocationPermissionResult = "location_permission_result"
    static let eventNotificationPermissionResult = "notification_permission_result"
    static let eventRideFirstFix = "ride_first_fix"
    static let eventRideNoFix = "ride_no_fix"

    enum OnboardingStep: Int, CaseIterable {
        case welcome = 0
        case tour = 1
        case setup = 2

        var id: String {
            switch self {
            case .welcome: "welcome"
            case .tour: "tour"
            case .setup: "setup"
            }
        }
    }

    enum LocationPermissionResult: String, CaseIterable {
        case precise
        case approximate
        case denied
        case deniedPermanently = "denied_permanently"
    }

    enum BackgroundLocationState: String, CaseIterable {
        case granted
        case denied
        case notAsked = "not_asked"
    }

    enum PermissionSurface: String, CaseIterable {
        case onboarding
        case start
        case settingsReturn = "settings_return"
    }

    enum NotificationPermissionResult: String, CaseIterable {
        case granted
        case denied
        case notRequired = "not_required"
    }

    enum WaitBucket: String, CaseIterable {
        case lt5s
        case s5_15 = "5_15s"
        case s15_30 = "15_30s"
        case s30_60 = "30_60s"
        case gt60s

        static func from(millis: Double) -> WaitBucket {
            if !millis.isFinite || millis < 5_000 { return .lt5s }
            if millis < 15_000 { return .s5_15 }
            if millis < 30_000 { return .s15_30 }
            if millis < 60_000 { return .s30_60 }
            return .gt60s
        }
    }

    enum AccuracyBucket: String, CaseIterable {
        case le10m
        case m10_30 = "10_30m"
        case m30_100 = "30_100m"
        case gt100m

        static func from(meters: Double) -> AccuracyBucket {
            guard meters.isFinite, meters >= 0 else { return .gt100m }
            if meters <= 10 { return .le10m }
            if meters <= 30 { return .m10_30 }
            if meters <= 100 { return .m30_100 }
            return .gt100m
        }
    }

    struct LocationDialogResolution: Equatable {
        let result: LocationPermissionResult
        let background: BackgroundLocationState
        let surface: PermissionSurface
        let stateKey: String
    }

    static func classifyLocationPermission(
        status: CLAuthorizationStatus,
        accuracy: CLAccuracyAuthorization,
        hasAskedAlways: Bool
    ) -> (result: LocationPermissionResult, background: BackgroundLocationState)? {
        switch status {
        case .authorizedAlways:
            let result: LocationPermissionResult = accuracy == .fullAccuracy ? .precise : .approximate
            return (result, .granted)
        case .authorizedWhenInUse:
            let result: LocationPermissionResult = accuracy == .fullAccuracy ? .precise : .approximate
            let background: BackgroundLocationState = hasAskedAlways ? .denied : .notAsked
            return (result, background)
        case .denied, .restricted:
            return (.deniedPermanently, .notAsked)
        case .notDetermined:
            return nil
        @unknown default:
            return nil
        }
    }

    /// What to do about a pending Always-upgrade prompt once the app has been active again for a
    /// moment. "Keep Only While Using" leaves the status at `.authorizedWhenInUse`, so Core Location
    /// may never call `locationManagerDidChangeAuthorization`; the host checks this shortly after
    /// `didBecomeActive` instead.
    enum PendingAlwaysDialogDecision: Equatable {
        /// Nothing to do: no prompt is pending (the delegate already reported the answer), or the
        /// app isn't active, so a system prompt is still on screen. A `didBecomeActive` from the
        /// While Using prompt can arrive after the Always request; this keeps it from answering
        /// for the rider.
        case none
        /// Stop waiting, and report this answer when there is one.
        case resolve(LocationDialogResolution?)
    }

    static func pendingAlwaysDialogDecision(
        awaitingAlwaysDialog: Bool,
        appIsActive: Bool,
        isOnboardingFinished: Bool,
        status: CLAuthorizationStatus,
        accuracy: CLAccuracyAuthorization,
        hasAskedAlways: Bool
    ) -> PendingAlwaysDialogDecision {
        guard awaitingAlwaysDialog, appIsActive else { return .none }
        guard isOnboardingFinished,
              let classified = classifyLocationPermission(
                  status: status,
                  accuracy: accuracy,
                  hasAskedAlways: hasAskedAlways
              ) else {
            return .resolve(nil)
        }
        return .resolve(LocationDialogResolution(
            result: classified.result,
            background: classified.background,
            surface: .start,
            stateKey: "\(classified.result.rawValue)|\(classified.background.rawValue)"
        ))
    }

    static func onboardingStepViewedProperties(step: String, stepIndex: Int) -> [String: Any] {
        [
            "step": step,
            "step_index": stepIndex
        ]
    }

    static func locationPermissionResultProperties(
        result: LocationPermissionResult,
        background: BackgroundLocationState,
        surface: PermissionSurface
    ) -> [String: Any] {
        [
            "result": result.rawValue,
            "background": background.rawValue,
            "surface": surface.rawValue
        ]
    }

    static func notificationPermissionResultProperties(
        result: NotificationPermissionResult,
        surface: PermissionSurface
    ) -> [String: Any] {
        [
            "result": result.rawValue,
            "surface": surface.rawValue
        ]
    }

    static func rideFirstFixProperties(
        waitMillis: Double,
        accuracyMeters: Double,
        isFirstRide: Bool
    ) -> [String: Any] {
        [
            "wait_bucket": WaitBucket.from(millis: waitMillis).rawValue,
            "accuracy_bucket": AccuracyBucket.from(meters: accuracyMeters).rawValue,
            "is_first_ride": isFirstRide
        ]
    }

    static func rideNoFixProperties(
        waitedMillis: Double,
        isFirstRide: Bool
    ) -> [String: Any] {
        [
            "waited_bucket": WaitBucket.from(millis: waitedMillis).rawValue,
            "is_first_ride": isFirstRide
        ]
    }
}
