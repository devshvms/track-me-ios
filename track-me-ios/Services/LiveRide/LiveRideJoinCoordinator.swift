import Foundation

/// TASK-468 (SCOPE_1.9.8 §14): joins a Live ride safely, as Android's `LiveRideJoinCoordinator` does.
///
/// - **Location first:** no roster seat is taken until the rider's recording can begin at once with
///   precise location. Otherwise the caller gets what's missing and shows today's permission flow.
/// - **Join, then record:** a rider who isn't already recording starts a ride in the host's activity.
///   If it can't start, the seat is released straight away, so no one sits in the roster unseen.
/// - A rider already recording keeps that ride and joins with it.
enum LiveRideJoinCoordinator {
    enum LocationNeed: Equatable {
        /// Location was never asked: ask for When In Use.
        case request
        /// Denied or restricted: today's recovery (open Settings).
        case deniedRecovery
        /// Allowed, but only approximate: riders on one map need precise positions.
        case precise
    }

    enum Outcome: Equatable {
        case joinedAndStarted
        case locationRequired(LocationNeed)
        case failed(message: String)
    }

    /// What location allows, before anything reaches the relays (Android checks fine location first).
    static func locationNeed(auth: LocationAuth, hasFullAccuracy: Bool) -> LocationNeed? {
        switch LocationStartDecision.action(for: auth) {
        case .requestWhenInUse: return .request
        case .deniedRecovery: return .deniedRecovery
        case .begin: return hasFullAccuracy ? nil : .precise
        }
    }

    @MainActor
    static func joinAndStartRecorder(
        auth: LocationAuth,
        hasFullAccuracy: Bool,
        invite: LiveRideDeepLink,
        activity: LiveRideActivity,
        watchersCount: Int?,
        manager: LiveRideManager,
        isRecording: () -> Bool,
        startRecorder: (RidePersona) -> Bool,
        localeCode: String? = nil
    ) async -> Outcome {
        if let need = locationNeed(auth: auth, hasFullAccuracy: hasFullAccuracy) {
            return .locationRequired(need)
        }
        switch await manager.join(invite, activity: activity, watchersCount: watchersCount) {
        case .failure(let error):
            return .failed(message: message(for: error, localeCode: localeCode))
        case .success:
            break
        }
        if !isRecording() {
            guard startRecorder(activity.persona) else {
                await manager.stopOrLeave(reason: .riderStopped)
                return .failed(message: LiveRideStrings.text("liveRideJoinFailed", localeCode: localeCode) ?? "")
            }
        }
        return .joinedAndStarted
    }

    /// The join's error, worded as Android's `formatLiveRideErrorMessage` words it: a known group
    /// reason (full, not found, ended or expired, signed out, rate limits) keeps its own text, and
    /// anything else reads "Couldn't join this live ride. Try again." (`fallbackId`; a host start
    /// passes `liveRideStartFailed`, as Android's start does).
    static func message(for error: Error, fallbackId: String = "liveRideJoinFailed", localeCode: String? = nil) -> String {
        let fallback = LiveRideStrings.text(fallbackId, localeCode: localeCode) ?? ""
        switch error {
        case let clientError as GroupJoinClientError:
            return clientError.errorDescription ?? fallback
        case let httpError as GroupHttpError:
            switch httpError.code {
            case "GROUP_FULL", "GROUP_NOT_FOUND", "JOIN_RATE_LIMITED", "RATE_LIMITED":
                return httpError.errorDescription ?? fallback
            case "ENDED", "EXPIRED":
                return GroupJoinClientError.expired.errorDescription ?? fallback
            default:
                return httpError.statusCode == 429 ? (httpError.errorDescription ?? fallback) : fallback
            }
        default:
            return fallback
        }
    }

}
