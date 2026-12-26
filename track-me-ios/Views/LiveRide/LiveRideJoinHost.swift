import FirebaseAuth
import SwiftUI

/// TASK-468 (SCOPE_1.9.8 §14): runs the join sheet for a pending invitation, as Android's
/// Navigation does: Join asks for location first when it was never asked, then joins and starts
/// the recorder (`LiveRideJoinCoordinator`); Watch opens the viewer; Sign in goes to Settings and
/// leaves the invitation pending.
struct LiveRideJoinHost: View {
    let invite: LiveRideDeepLink
    let onSignIn: () -> Void
    let onFinished: () -> Void

    @State private var isJoining = false
    @State private var errorMessage: String?
    @State private var prompt = LiveRideLocationPrompt()

    var body: some View {
        LiveRideJoinSheet(
            invite: invite,
            isAuthenticated: Auth.auth().currentUser != nil,
            isJoining: isJoining,
            errorMessage: errorMessage,
            onWatch: { sessionId in
                onFinished()
                TrustedWatchersManager.shared.openLiveSession(sessionId: sessionId)
            },
            onJoin: { activity, watchersCount in
                Task { await join(activity: activity, watchersCount: watchersCount) }
            },
            onSignIn: {
                errorMessage = nil
                onSignIn()
            }
        )
    }

    private func join(activity: LiveRideActivity, watchersCount: Int?) async {
        guard !isJoining else { return }
        errorMessage = nil
        let tracking = TrackingManager.shared
        if LiveRideJoinCoordinator.locationNeed(auth: tracking.locationAuthorization,
                                                hasFullAccuracy: tracking.hasFullAccuracyLocation) == .request {
            await prompt.requestWhenInUse()
        }
        isJoining = true
        let outcome = await LiveRideJoinCoordinator.joinAndStartRecorder(
            auth: tracking.locationAuthorization,
            hasFullAccuracy: tracking.hasFullAccuracyLocation,
            invite: invite,
            activity: activity,
            watchersCount: watchersCount,
            manager: .shared,
            isRecording: { tracking.state != .idle },
            startRecorder: { tracking.startTrackingForLiveRide(persona: $0) }
        )
        isJoining = false
        switch outcome {
        case .joinedAndStarted:
            onFinished()
        case .locationRequired(let need):
            errorMessage = Self.message(for: need)
        case .failed(let message):
            errorMessage = message
        }
    }

    /// Android's two texts: precise location when only approximate is allowed, otherwise the
    /// permission itself.
    static func message(for need: LiveRideJoinCoordinator.LocationNeed, localeCode: String? = nil) -> String {
        switch need {
        case .precise: return LocalizationHelper.localized("Precise location needed", localeCode: localeCode)
        case .request, .deniedRecovery: return LocalizationHelper.localized("Location Permission Required", localeCode: localeCode)
        }
    }
}
