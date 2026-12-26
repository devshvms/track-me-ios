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
                    shareLiveEnabled: shareLiveEnabled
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
                onRequestRemove: { watcherToRemove = $0 }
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

    var body: some View {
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
            case let .active(headline, link, stopLabel):
                activeSection(headline: headline, link: link, stopLabel: stopLabel)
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

    private func activeSection(headline: String, link: String?, stopLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            card(fill: BrandColor.primary.opacity(0.12)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(headline)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let link {
                        Text(link)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { shareButton(link); copyButton(link) }
                        VStack(spacing: 10) { shareButton(link); copyButton(link) }
                    }
                }
            }
            Button(role: .destructive, action: onStopOrLeave) {
                Label(stopLabel, systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(BrandColor.destructive)
            .controlSize(.large)
        }
    }

    private func shareButton(_ link: String?) -> some View {
        Button(action: onShareLink) {
            Label(state.shareLinkLabel, systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.borderedProminent)
        .tint(BrandColor.primaryFill)
        .disabled(link == nil)
    }

    private func copyButton(_ link: String?) -> some View {
        Button(action: onCopyLink) {
            Label(state.copyLinkLabel, systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 28)
        }
        .buttonStyle(.bordered)
        .tint(BrandColor.primary)
        .disabled(link == nil)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(state.durationChips, id: \.minutes) { chip in
                    durationChip(chip)
                }
            }
            Text(state.durationNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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

    private func durationChip(_ chip: LiveRideSharePresentation.DurationChip) -> some View {
        let selected = chip.minutes == durationMinutes
        return Button { durationMinutes = chip.minutes } label: {
            Text(chip.label)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 36)
                .padding(.horizontal, 6)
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
