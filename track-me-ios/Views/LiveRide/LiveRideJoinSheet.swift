import SwiftUI

/// TASK-468 (SCOPE_1.9.8 §14): the sheet a Live ride link opens, iOS's twin of Android's
/// `LiveRideJoinSheet`. It fetches the session once for the host's name, activity and counts.
/// `LiveRideJoinPresentation` decides what shows; the caller joins (`LiveRideJoinCoordinator`) and
/// opens the viewer for Watch.
struct LiveRideJoinSheet: View {
    let invite: LiveRideDeepLink
    let isAuthenticated: Bool
    let isJoining: Bool
    let errorMessage: String?
    let onWatch: (String) -> Void
    let onJoin: (LiveRideActivity, Int?) -> Void
    let onSignIn: () -> Void
    let fetchSnapshot: (String) async -> LiveSessionFetchResult

    @Environment(\.dismiss) private var dismiss
    @State private var snapshot: LiveSessionSnapshot?
    @State private var isFetching: Bool
    @State private var sessionEndedOrMissing = false

    init(
        invite: LiveRideDeepLink,
        isAuthenticated: Bool,
        isJoining: Bool,
        errorMessage: String?,
        onWatch: @escaping (String) -> Void,
        onJoin: @escaping (LiveRideActivity, Int?) -> Void,
        onSignIn: @escaping () -> Void,
        fetchSnapshot: @escaping (String) async -> LiveSessionFetchResult = { sessionId in
            await LiveSessionViewerRepository().fetchSnapshot(sessionId: sessionId)
        }
    ) {
        self.invite = invite
        self.isAuthenticated = isAuthenticated
        self.isJoining = isJoining
        self.errorMessage = errorMessage
        self.onWatch = onWatch
        self.onJoin = onJoin
        self.onSignIn = onSignIn
        self.fetchSnapshot = fetchSnapshot
        _isFetching = State(initialValue: !(invite.sessionId ?? "").isEmpty)
    }

    var body: some View {
        ScrollView {
            LiveRideJoinSheetContent(
                state: LiveRideJoinPresentation(
                    invite: invite,
                    snapshot: snapshot,
                    isFetchingPreview: isFetching,
                    sessionEndedOrMissing: sessionEndedOrMissing,
                    isAuthenticated: isAuthenticated,
                    isJoining: isJoining,
                    errorMessage: errorMessage
                ),
                onWatch: onWatch,
                onJoin: onJoin,
                onSignIn: onSignIn,
                onCancel: { dismiss() }
            )
        }
        .task(id: invite.sessionId) { await loadSession() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Opaque, as the old sheets are through their NavigationStack: iOS 26's default glass
        // showed Home's cards through the text at the medium height.
        .presentationBackground(Color(uiColor: .systemBackground))
    }

    private func loadSession() async {
        guard let sessionId = invite.sessionId, !sessionId.isEmpty else {
            isFetching = false
            return
        }
        switch await fetchSnapshot(sessionId) {
        case .success(let fetched):
            snapshot = fetched
            sessionEndedOrMissing = !fetched.isActive
        case .notFoundOrExpired:
            sessionEndedOrMissing = true
        case .error:
            // As on Android: keep the link's choices; Watch or Join reports its own error.
            break
        }
        isFetching = false
    }
}

/// The sheet's content for a given state, separate so render tests can draw every state.
struct LiveRideJoinSheetContent: View {
    let state: LiveRideJoinPresentation
    let onWatch: (String) -> Void
    let onJoin: (LiveRideActivity, Int?) -> Void
    let onSignIn: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let loading = state.loadingLine {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(loading)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let ended = state.endedNotice {
                notice(ended, foreground: .secondary, background: Color(UIColor.secondarySystemBackground))
            }
            if let error = state.errorMessage {
                notice(error, foreground: BrandColor.destructiveText, background: BrandColor.destructive.opacity(0.12))
            }
            if let consent = state.joinConsent {
                Text(consent)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: Self.symbol(for: state.activity))
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(BrandColor.primary)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let counts = state.countsLine {
                    Text(counts)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BrandColor.primary)
                } else if let badge = state.watchOnlyBadge {
                    Text(badge)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 10) {
            switch state.join {
            case .join(let label):
                Button { onJoin(state.activity, state.watchersCount) } label: {
                    if state.isJoining {
                        ProgressView().tint(BrandColor.onPrimary).frame(maxWidth: .infinity, minHeight: 32)
                    } else {
                        Text(label).frame(maxWidth: .infinity, minHeight: 32)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(BrandColor.primaryFill)
                .controlSize(.large)
                .disabled(state.isJoining)
            case .signInToJoin(let label):
                Button(action: onSignIn) { Text(label).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.borderedProminent)
                    .tint(BrandColor.primaryFill)
                    .controlSize(.large)
                    .disabled(state.isJoining)
            case .hidden:
                EmptyView()
            }

            switch state.watch {
            case .primary(let sessionId):
                Button { onWatch(sessionId) } label: { watchLabel }
                    .buttonStyle(.borderedProminent)
                    .tint(BrandColor.primaryFill)
                    .controlSize(.large)
            case .secondary(let sessionId):
                Button { onWatch(sessionId) } label: { watchLabel }
                    .buttonStyle(.bordered)
                    .tint(BrandColor.primary)
                    .controlSize(.large)
                    .disabled(!state.isWatchEnabled)
            case .hidden:
                EmptyView()
            }

            HStack {
                Spacer()
                Button(state.cancelLabel, action: onCancel)
                    .foregroundStyle(BrandColor.primary)
            }
        }
    }

    private var watchLabel: some View {
        Label(state.watchLabel, systemImage: "eye")
            .frame(maxWidth: .infinity, minHeight: 32)
    }

    private func notice(_ text: String, foreground: Color, background: Color) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(foreground)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(background))
    }

    /// Android's `activityIcon`: walk, run, a bicycle for cycle and bike, a car.
    static func symbol(for activity: LiveRideActivity) -> String {
        switch activity {
        case .walk: return "figure.walk"
        case .run: return "figure.run"
        case .cycle, .bike: return "bicycle"
        case .car: return "car.fill"
        }
    }
}
