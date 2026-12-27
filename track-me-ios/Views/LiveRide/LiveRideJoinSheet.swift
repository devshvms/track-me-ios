import MapKit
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
                    errorMessage: errorMessage,
                    distanceUnit: UnitSettings.shared.unit
                ),
                onWatch: onWatch,
                onJoin: onJoin,
                onSignIn: onSignIn,
                onCancel: { dismiss() }
            )
        }
        .task(id: invite.sessionId) { await loadSession() }
        // Large only: the board's map fills the top, and a medium sheet would show little else.
        .presentationDetents([.large])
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

/// The sheet's content for a given state, separate so render tests can draw every state. Laid out
/// as the LiveJoin board: the host on a map with Back and a "Live" pill over it, then a card with
/// the title, "Cycling · 18m · 6.2 km", the riders and watchers tiles, Watch beside Join, and the note.
struct LiveRideJoinSheetContent: View {
    let state: LiveRideJoinPresentation
    let onWatch: (String) -> Void
    let onJoin: (LiveRideActivity, Int?) -> Void
    let onSignIn: () -> Void
    let onCancel: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: -24) {
            mapArea
                .frame(height: 320)
                .clipped()
                .overlay(alignment: .topLeading) { topBar }
            card
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Map

    @ViewBuilder
    private var mapArea: some View {
        if let host = state.hostPoint {
            Map(initialPosition: .automatic, interactionModes: []) {
                if state.route.count > 1 {
                    MapPolyline(coordinates: state.route.map(\.coordinate))
                        .stroke(BrandColor.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                Annotation("", coordinate: host.coordinate, anchor: .center) { hostMarker }
            }
            .accessibilityHidden(true)
        } else {
            ZStack {
                Color(UIColor.secondarySystemBackground)
                Image(systemName: state.ridersSystemImage)
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(BrandColor.primary.opacity(0.35))
            }
            .accessibilityHidden(true)
        }
    }

    private var hostMarker: some View {
        VStack(spacing: 4) {
            Text(state.hostFirstName.flatMap { $0.first.map { String($0).uppercased() } } ?? "")
                .font(.headline.weight(.bold))
                .foregroundStyle(BrandColor.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white))
                .overlay(Circle().stroke(BrandColor.primary, lineWidth: 3))
            if let name = state.hostFirstName {
                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.12)))
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: onCancel) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(white: 0.12))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white).shadow(color: .black.opacity(0.15), radius: 4, y: 2))
            }
            .accessibilityLabel(state.cancelLabel)
            if let live = state.liveBadge {
                HStack(spacing: 6) {
                    Circle().fill(BrandColor.success).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(live).font(.subheadline.weight(.semibold)).foregroundStyle(Color(white: 0.12))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Capsule().fill(Color.white).shadow(color: .black.opacity(0.15), radius: 4, y: 2))
            }
        }
        .padding(16)
    }

    // MARK: - Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle = state.subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                }
                if let badge = state.watchOnlyBadge {
                    Text(badge).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            if let loading = state.loadingLine {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(loading).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let ended = state.endedNotice {
                notice(ended, foreground: .secondary, background: Color(UIColor.secondarySystemBackground))
            }
            if let error = state.errorMessage {
                notice(error, foreground: BrandColor.destructiveText, background: BrandColor.destructive.opacity(0.12))
            }
            tiles
            actions
            if let consent = state.joinConsent {
                Text(consent)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
                .fill(Color(UIColor.systemBackground))
                .shadow(color: .black.opacity(0.18), radius: 15, y: -8)
        )
    }

    /// Icons with numbers, not words (Product, 26 Dec 07:08). A count that isn't known isn't shown.
    @ViewBuilder
    private var tiles: some View {
        if state.ridersCount != nil || state.watchersCount != nil {
            HStack(spacing: 10) {
                if let riders = state.ridersCount {
                    tile(systemImage: state.ridersSystemImage, count: riders, label: state.ridersAccessibilityLabel)
                }
                if let watchers = state.watchersCount {
                    tile(systemImage: "eye", count: watchers, label: state.watchersAccessibilityLabel)
                }
            }
        }
    }

    private func tile(systemImage: String, count: Int, label: String?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage).font(.body.weight(.semibold)).foregroundStyle(.secondary)
            Text("\(count)").font(.title3.bold()).monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "\(count)")
    }

    /// Watch (outlined) beside Join (filled); a watch-only link's Watch fills the row. Stacked at
    /// accessibility text sizes, so neither label is cut off.
    @ViewBuilder
    private var actions: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 10) { watchButton; joinButton }
        } else {
            HStack(spacing: 10) { watchButton; joinButton }
        }
    }

    @ViewBuilder
    private var watchButton: some View {
        switch state.watch {
        case .primary(let sessionId):
            Button { onWatch(sessionId) } label: { buttonText(state.watchLabel) }
                .buttonStyle(LiveJoinButtonStyle(filled: true))
        case .secondary(let sessionId):
            Button { onWatch(sessionId) } label: { buttonText(state.watchLabel) }
                .buttonStyle(LiveJoinButtonStyle(filled: false))
                .disabled(!state.isWatchEnabled)
        case .hidden:
            EmptyView()
        }
    }

    @ViewBuilder
    private var joinButton: some View {
        switch state.join {
        case .join(let label):
            Button { onJoin(state.activity, state.watchersCount) } label: {
                if state.isJoining {
                    ProgressView().tint(BrandColor.onPrimary)
                } else {
                    buttonText(label)
                }
            }
            .buttonStyle(LiveJoinButtonStyle(filled: true))
            .disabled(state.isJoining)
        case .signInToJoin(let label):
            Button(action: onSignIn) { buttonText(label) }
                .buttonStyle(LiveJoinButtonStyle(filled: true))
                .disabled(state.isJoining)
        case .hidden:
            EmptyView()
        }
    }

    private func buttonText(_ text: String) -> some View {
        Text(text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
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
}

/// The board's two action buttons: 14 pt corners, at least 52 pt tall, Join filled and Watch
/// outlined in the brand blue.
private struct LiveJoinButtonStyle: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .font(.body.weight(.bold))
            .foregroundStyle(filled ? BrandColor.onPrimary : BrandColor.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(shape.fill(filled ? BrandColor.primaryFill : Color.clear))
            .overlay(shape.strokeBorder(filled ? Color.clear : BrandColor.primary, lineWidth: 1.5))
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}
