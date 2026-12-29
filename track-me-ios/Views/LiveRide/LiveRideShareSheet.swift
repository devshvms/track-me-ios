import SwiftUI

/// TASK-468 (SCOPE_1.9.8 §14): the Live ride share sheet, iOS's twin of Android's
/// `LiveRideShareSheet`. `LiveRideSharePresentation` decides what shows; this view keeps the picked
/// duration and the "Share live" switch, and asks before removing a trusted watcher.
struct LiveRideShareSheet: View {
    let liveRideState: LiveRideState
    let activity: LiveRideActivity
    let isAuthenticated: Bool
    let isRecordingActive: Bool
    let trustedWatchers: [TrustedWatcher]
    let onStartLiveRide: (_ durationMinutes: Int, _ notifyWatchersOnEnd: Bool) -> Void
    var onStartRideWithoutLive: (() -> Void)?
    let onStopOrLeave: () -> Void
    let onShareLink: () -> Void
    let onCopyLink: () -> Void
    let onInviteWatcher: () -> Void
    let onToggleWatcherAutoNotify: (_ uid: String, _ enabled: Bool) -> Void
    let onRemoveWatcher: (_ uid: String) -> Void
    /// The system share sheet for Share link and Invite watcher, presented from inside this sheet:
    /// SwiftUI drops a second sheet on the view that is already presenting this one.
    var sharePayload: Binding<ShareSheetPayload?> = .constant(nil)
    /// The board's switches: "Let friends join" (`LiveRideManager.allowsJoining`) and "Notify trusted
    /// watchers" (the notice at stop), and the link handed out while joining is on or off.
    var allowsJoining: Binding<Bool> = .constant(true)
    var notifyWatchersOnEnd: Binding<Bool> = .constant(true)
    var linkToShare: String?

    @Environment(\.dismiss) private var dismiss
    @State private var durationMinutes = LiveRideSharePresentation.defaultDurationMinutes
    @State private var shareLiveEnabled = true
    @State private var watcherToRemove: TrustedWatcher?

    var body: some View {
        ScrollView {
            LiveRideShareSheetContent(
                state: LiveRideSharePresentation(
                    state: liveRideState,
                    activity: activity,
                    isAuthenticated: isAuthenticated,
                    isRecordingActive: isRecordingActive,
                    offersRideWithoutLive: onStartRideWithoutLive != nil,
                    shareLiveEnabled: shareLiveEnabled,
                    linkToShare: linkToShare,
                    // The notice at stop reaches the watchers the server took at start.
                    autoNotifyWatchers: liveRideState.notifiedWatchersCount,
                    selectedDurationMinutes: durationMinutes
                ),
                trustedWatchers: trustedWatchers,
                durationMinutes: $durationMinutes,
                shareLiveEnabled: $shareLiveEnabled,
                onStart: { action in
                    switch action {
                    case .rideWithoutLive: onStartRideWithoutLive?()
                    case .startAndShare, .goLive:
                        // As on Android: watchers hear when the session ends.
                        onStartLiveRide(durationMinutes, true)
                    }
                    dismiss()
                },
                onStopOrLeave: {
                    onStopOrLeave()
                    dismiss()
                },
                onShareLink: onShareLink,
                onCopyLink: onCopyLink,
                onInviteWatcher: onInviteWatcher,
                onToggleWatcherAutoNotify: onToggleWatcherAutoNotify,
                onRequestRemove: { watcherToRemove = $0 },
                allowsJoining: allowsJoining,
                notifyWatchersOnEnd: notifyWatchersOnEnd,
                onClose: { dismiss() }
            )
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Opaque, as the old sheets are through their NavigationStack: iOS 26's default glass
        // showed Home's cards through the text at the medium height.
        .presentationBackground(Color(uiColor: .systemBackground))
        .sheet(item: sharePayload) { payload in
            ShareSheet(activityItems: payload.activityItems)
        }
        .confirmationDialog(
            LocalizationHelper.localized("Remove trusted watcher?"),
            isPresented: Binding(get: { watcherToRemove != nil }, set: { if !$0 { watcherToRemove = nil } }),
            titleVisibility: .visible,
            presenting: watcherToRemove
        ) { watcher in
            Button(LocalizationHelper.localized("Remove watcher"), role: .destructive) {
                onRemoveWatcher(watcher.uid)
                watcherToRemove = nil
            }
            Button(LocalizationHelper.localized("Cancel"), role: .cancel) { watcherToRemove = nil }
        } message: { watcher in
            Text(LocalizationHelper.formatted(
                "Remove %@ from trusted watchers? They will no longer receive live ride alerts automatically.",
                watcher.displayName.isEmpty ? LocalizationHelper.localized("Unknown") : watcher.displayName
            ))
        }
    }
}

/// The sheet's content for a given state, separate so render tests can draw every state.
struct LiveRideShareSheetContent: View {
    let state: LiveRideSharePresentation
    let trustedWatchers: [TrustedWatcher]
    @Binding var durationMinutes: Int
    @Binding var shareLiveEnabled: Bool
    let onStart: (LiveRideSharePresentation.StartAction) -> Void
    let onStopOrLeave: () -> Void
    let onShareLink: () -> Void
    let onCopyLink: () -> Void
    let onInviteWatcher: () -> Void
    let onToggleWatcherAutoNotify: (String, Bool) -> Void
    let onRequestRemove: (TrustedWatcher) -> Void
    /// The board's two switches and its close button (a live session only).
    var allowsJoining: Binding<Bool> = .constant(true)
    var notifyWatchersOnEnd: Binding<Bool> = .constant(true)
    var onClose: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showsWatcherList = false

    var body: some View {
        if let board = state.board {
            activeBoard(board)
        } else {
            setupLayout
        }
    }

    // MARK: - A live session, as the LiveShare board

    private func activeBoard(_ board: LiveRideSharePresentation.ActiveBoard) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 12) {
                Text(board.title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(UIColor.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(board.closeLabel)
            }
            Text(board.body)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let linkText = board.linkText {
                HStack(spacing: 8) {
                    Text(linkText)
                        .font(.subheadline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(action: onCopyLink) {
                        Text(board.copyLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(UIColor.tertiarySystemFill)))
                    }
                }
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
            }
            Button(action: onShareLink) {
                Label(board.shareLinkLabel, systemImage: "person.wave.2")
                    .font(.headline)
                    .foregroundStyle(BrandColor.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(BrandColor.primaryFill))
            }
            .disabled(board.linkText == nil)
            switches(board)
            if showsWatcherList {
                watchersSection
            }
            footer(board)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func switches(_ board: LiveRideSharePresentation.ActiveBoard) -> some View {
        VStack(spacing: 0) {
            if board.showsLetJoin {
                switchRow(board.letJoinLabel, subtitle: board.letJoinSubtitle, isOn: allowsJoining)
                Divider()
            }
            if board.showsNotify {
                switchRow(board.notifyLabel, subtitle: board.notifySubtitle, isOn: notifyWatchersOnEnd)
                Divider()
            }
            Button { withAnimation(.easeInOut(duration: 0.2)) { showsWatcherList.toggle() } } label: {
                HStack {
                    Text(board.manageWatchersLabel).font(.body.weight(.semibold)).foregroundStyle(BrandColor.primary)
                    Spacer()
                    Image(systemName: showsWatcherList ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(showsWatcherList ? .isSelected : [])
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(UIColor.secondarySystemBackground)))
    }

    private func switchRow(_ title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(BrandColor.primaryFill)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    /// The counts as icons with numbers (Product, 26 Dec 07:08), and Stop sharing.
    private func footer(_ board: LiveRideSharePresentation.ActiveBoard) -> some View {
        HStack(spacing: 14) {
            if board.ridersCount != nil || board.watchersCount != nil {
                Circle().fill(BrandColor.success).frame(width: 8, height: 8).accessibilityHidden(true)
            }
            if let riders = board.ridersCount {
                count(systemImage: board.ridersSystemImage, value: riders, label: board.ridersAccessibilityLabel)
            }
            if let watchers = board.watchersCount {
                count(systemImage: "eye", value: watchers, label: board.watchersAccessibilityLabel)
            }
            Spacer(minLength: 8)
            Button(role: .destructive, action: onStopOrLeave) {
                Text(board.stopLabel)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(BrandColor.destructiveText)
                    .multilineTextAlignment(.trailing)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
    }

    private func count(systemImage: String, value: Int, label: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text("\(value)").font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "\(value)")
    }

    // MARK: - Before a ride is live

    private var setupLayout: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Text(state.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let notice = state.authNotice {
                card {
                    Text(notice)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            switch state.mode {
            case .active:
                // A live session has a board (`activeBoard`), so it never reaches this layout.
                EmptyView()
            case let .setup(showsSwitch, showsDuration, action, label, isEnabled):
                setupSection(showsSwitch: showsSwitch, showsDuration: showsDuration, action: action,
                             label: label, isEnabled: isEnabled)
            }
            Divider().padding(.vertical, 4)
            watchersSection
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.title2.weight(.semibold))
                .foregroundStyle(BrandColor.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(state.noun)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BrandColor.primary)
            }
        }
    }

    @ViewBuilder
    private func setupSection(showsSwitch: Bool, showsDuration: Bool, action: LiveRideSharePresentation.StartAction,
                              label: String, isEnabled: Bool) -> some View {
        if showsSwitch {
            card {
                Toggle(state.shareLiveLabel, isOn: $shareLiveEnabled)
                    .font(.subheadline.weight(.medium))
                    .tint(BrandColor.primaryFill)
            }
        }
        if showsDuration {
            Text(state.durationTitle)
                .font(.subheadline.weight(.semibold))
            let primaryChip = state.durationChips.first { LiveShareDurations.isLiveRideUntilRideStops($0.minutes) }
            let timeChips = state.durationChips.filter { !LiveShareDurations.isLiveRideUntilRideStops($0.minutes) }
            VStack(alignment: .leading, spacing: 8) {
                if let primaryChip {
                    durationChip(primaryChip, fullWidth: true)
                }
                let timeColumns = Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: dynamicTypeSize >= .accessibility1 ? 2 : 3
                )
                LazyVGrid(columns: timeColumns, alignment: .leading, spacing: 8) {
                    ForEach(timeChips, id: \.minutes) { chip in
                        durationChip(chip, fullWidth: false)
                    }
                }
            }
            Text(state.note(forDurationMinutes: durationMinutes))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if state.showsLetJoinAtSetup {
            card {
                Toggle(isOn: allowsJoining) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.letJoinLabel).font(.subheadline.weight(.medium))
                        Text(state.letJoinSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(BrandColor.primaryFill)
            }
        }
        Button { onStart(action) } label: {
            if state.isStarting {
                ProgressView().tint(BrandColor.onPrimary).frame(maxWidth: .infinity, minHeight: 32)
            } else {
                Text(label).frame(maxWidth: .infinity, minHeight: 32)
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(BrandColor.primaryFill)
        .controlSize(.large)
        .disabled(!isEnabled)
    }

    private func durationChip(_ chip: LiveRideSharePresentation.DurationChip, fullWidth: Bool) -> some View {
        let selected = chip.minutes == durationMinutes
        return Button { durationMinutes = chip.minutes } label: {
            Text(chip.label)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(fullWidth ? nil : 1)
                .minimumScaleFactor(fullWidth ? 1.0 : 0.8)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 36)
                .padding(.horizontal, 12)
                .padding(.vertical, fullWidth ? 8 : 0)
                .foregroundStyle(selected ? BrandColor.onPrimary : Color.primary)
                .background(Capsule().fill(selected ? BrandColor.primaryFill : Color(UIColor.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var watchersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    watchersTitle
                    Spacer()
                    inviteButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    watchersTitle
                    inviteButton
                }
            }
            if trustedWatchers.isEmpty {
                card {
                    Text(state.watchersEmpty)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ForEach(trustedWatchers) { watcher in
                    watcherRow(watcher)
                }
            }
        }
    }

    private var watchersTitle: some View {
        Text(state.watchersTitle).font(.headline)
    }

    private var inviteButton: some View {
        Button(action: onInviteWatcher) {
            Label(state.inviteWatcherLabel, systemImage: "person.badge.plus").font(.subheadline.weight(.medium))
        }
        .foregroundStyle(BrandColor.primary)
        .disabled(!state.isInviteEnabled)
    }

    private func watcherRow(_ watcher: TrustedWatcher) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(watcher.displayName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(state.autoNotifyLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { watcher.autoNotify },
                set: { onToggleWatcherAutoNotify(watcher.uid, $0) }
            ))
            .labelsHidden()
            .tint(BrandColor.primaryFill)
            .accessibilityLabel(LocalizationHelper.formatted("Auto-notify %@", watcher.displayName))
            Button(role: .destructive) { onRequestRemove(watcher) } label: {
                Image(systemName: "trash").font(.subheadline).frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .foregroundStyle(BrandColor.destructiveText)
            .accessibilityLabel(LocalizationHelper.localized("Remove watcher"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(UIColor.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func card<Content: View>(fill: Color = Color(UIColor.secondarySystemBackground),
                                     @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
    }
}
