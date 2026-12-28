import SwiftUI

struct HomeDashboardDeck: View {
    let summary: HomeDashboardSummary?
    let isReconciling: Bool
    let hasSampleRide: Bool
    let routePoints: [HomeDashboardRoutePoint]
    let groupActive: Bool
    let groupMemberCount: Int
    let syncNeedsAction: Bool
    let isOffline: Bool
    let isVisible: Bool
    let onOpenRecent: (HomeRecentActivity) -> Void
    let onOpenHistory: () -> Void
    let onOpenCommunity: () -> Void
    let onOpenGroupMap: () -> Void
    let onOpenGamification: () -> Void
    let scrollToTopRequest: Int
    var onOpenLiveSharing: () -> Void = {}
    var liveSharingActive = false
    var isStandbyActive = false
    var onStopStandby: (() -> Void)? = nil
    var showHandsFreeTip = false
    var onEnableHandsFree: (() -> Void)? = nil
    var onDismissHandsFreeTip: (() -> Void)? = nil
    var watcherInboxInvite: WatcherInboxInvite? = nil
    var onWatchLiveInvite: (WatcherInboxInvite) -> Void = { _ in }
    var trustedWatcherCount: Int = 0
    var onManageWatchers: (() -> Void)? = nil
    var onShareEarlyRoute: (UUID) -> Void = { _ in }
    var classicLayoutOn: Bool = false
    var classicWeekGoal: Int = ClassicHomeLayout.defaultWeeklyGoal
    var classicRecapReady: Bool = false
    var rxLiveRide: Bool = false
    /// TASK-468: the Live ride card's counts while live (`LiveRideHomeCopy.homeCardCounts`).
    var liveRideCountsLine: String? = nil
    /// TASK-468: whether a Live ride is live (host or joined); nil keeps the live share's state.
    var liveRideActive: Bool? = nil
    var topBarClearance: CGFloat = 0
    var onSelectWeekGoal: ((Int) -> Void)? = nil
    var onOpenRecap: (() -> Void)? = nil
    var onCloseRecap: (() -> Void)? = nil

    private static let worldCatalog: WorldCatalog? = try? WorldCatalog.bundled()

    @ObservedObject private var unitSettings = UnitSettings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showHowItWorks = false
    @State private var showLiveSharingInfo = false
    @State private var showGoalSheet = false
    @Environment(\.colorScheme) private var colorScheme

    private var classicCardsModel: ClassicHomeCards? {
        guard classicLayoutOn, let summary, let catalog = Self.worldCatalog else { return nil }
        return ClassicHomeCards.make(
            gamificationMillis: summary.gamificationActiveDurationMillis,
            week: WorldWeekNumbers(
                trips: summary.currentWeek.activityCount,
                distanceMeters: summary.currentWeek.distanceMeters,
                activeMillis: summary.currentWeek.activeDurationMillis
            ),
            weekStart: ClassicHomeCards.weekStartDate(fromEpochDay: summary.currentWeek.weekStartEpochDay),
            weekGoal: classicWeekGoal,
            lastTripStartedAt: summary.latestActivity.map {
                Date(timeIntervalSince1970: TimeInterval($0.startedAtEpochMillis) / 1_000)
            },
            hasLastTrip: summary.latestActivity != nil,
            recapReady: classicRecapReady && onOpenRecap != nil,
            liveRideOn: rxLiveRide,
            unit: unitSettings.unit,
            catalog: catalog
        )
    }

    var body: some View {
        ScrollView {
            // A plain VStack, not LazyVStack: the deck has at most about ten cards, and twice on
            // a loaded Simulator the lazy stack laid the staggered cards out but never drew them
            // until a scroll (Product 26 Dec 18:06). An eager stack draws every card it lays out.
            VStack(spacing: classicLayoutOn ? 12 : 14) {
                if isStandbyActive {
                    StandbyBannerCard(
                        onStop: { onStopStandby?() }
                    )
                    .id("standby_mode_banner")
                    .dashboardCardMotion(
                        orderFromTop: 0,
                        total: 5,
                        isVisible: isVisible,
                        reduceMotion: reduceMotion
                    )
                } else if showHandsFreeTip {
                    HandsFreeTipBannerCard(
                        onEnable: { onEnableHandsFree?() },
                        onDismiss: { onDismissHandsFreeTip?() }
                    )
                    .id("hands_free_opt_in")
                    .dashboardCardMotion(
                        orderFromTop: 0,
                        total: 5,
                        isVisible: isVisible,
                        reduceMotion: reduceMotion
                    )
                    .task(id: isVisible && showHandsFreeTip) {
                        guard isVisible && showHandsFreeTip else { return }
                        TelemetryManager.shared.trackHandsFreeOfferShown(surface: "home_top_slot")
                    }
                }

                if let watcherInboxInvite {
                    Group {
                        // TASK-468: Live ride's invitation card in place of the old banner (§14).
                        if rxLiveRide {
                            LiveRideInviteCard(invite: watcherInboxInvite) { onWatchLiveInvite(watcherInboxInvite) }
                        } else {
                            WatcherInboxBannerCard(
                                invite: watcherInboxInvite,
                                onWatch: { onWatchLiveInvite(watcherInboxInvite) }
                            )
                        }
                    }
                    .dashboardCardMotion(
                        orderFromTop: 0,
                        total: 5,
                        isVisible: isVisible,
                        reduceMotion: reduceMotion
                    )
                }

                if let summary, !isReconciling || summary.lifetimeActivityCount > 0 {
                    contextualCard
                        .dashboardCardMotion(
                            orderFromTop: 0,
                            total: 4,
                            isVisible: isVisible,
                            reduceMotion: reduceMotion
                        )

                    if let classicCards = classicCardsModel {
                        let snapshot = GamificationEngine.deriveSnapshot(facts: summary.toGamificationFacts())
                        ForEach(Array(classicCards.order.enumerated()), id: \.element) { idx, card in
                            classicCardView(card, summary: summary, snapshot: snapshot, model: classicCards)
                                .dashboardCardMotion(
                                    orderFromTop: min(idx + 1, 4),
                                    total: classicCards.order.count + 1,
                                    isVisible: isVisible,
                                    reduceMotion: reduceMotion
                                )
                        }

                        if isReconciling, summary.lifetimeActivityCount > 0 {
                            Text(LocalizationHelper.localized("Preparing your activity history…"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                        }
                    } else {
                        legacyLiveCards
                            .dashboardCardMotion(
                                // Second in the deck, so it staggers in after the contextual notice
                                // rather than alongside it.
                                orderFromTop: 1,
                                total: 4,
                                isVisible: isVisible,
                                reduceMotion: reduceMotion
                            )

                        Group {
                            if summary.lifetimeActivityCount == 0 {
                                EmptyDashboardCard(hasSampleRide: hasSampleRide)
                            } else {
                                WeeklySummaryCard(summary: summary, unit: unitSettings.unit)
                            }
                        }
                        .dashboardCardMotion(
                            orderFromTop: 1,
                            total: 4,
                            isVisible: isVisible,
                            reduceMotion: reduceMotion
                        )

                        if isReconciling, summary.lifetimeActivityCount > 0 {
                            Text(LocalizationHelper.localized("Preparing your activity history…"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                        }

                        if let insight = summary.insight {
                            InsightCard(
                                insight: insight,
                                unit: unitSettings.unit,
                                onShareEarlyRoute: onShareEarlyRoute
                            )
                                .dashboardCardMotion(
                                    orderFromTop: 2,
                                    total: 5,
                                    isVisible: isVisible,
                                    reduceMotion: reduceMotion
                                )
                        }

                        let facts = summary.toGamificationFacts()
                        let snapshot = GamificationEngine.deriveSnapshot(facts: facts)
                        GamificationProgressCard(
                            snapshot: snapshot,
                            onOpenProgress: onOpenGamification
                        )
                        .dashboardCardMotion(
                            orderFromTop: 3,
                            total: 5,
                            isVisible: isVisible,
                            reduceMotion: reduceMotion
                        )

                        if let recent = summary.latestActivity {
                            RecentActivityCard(
                                recent: recent,
                                routePoints: routePoints,
                                unit: unitSettings.unit,
                                onOpen: { onOpenRecent(recent) },
                                onOpenHistory: onOpenHistory
                            )
                            .dashboardCardMotion(
                                orderFromTop: 3,
                                total: 4,
                                isVisible: isVisible,
                                reduceMotion: reduceMotion
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            // Classic's first card sits 12 pt under the status bar or the switch (Product 27 Dec,
            // Android #111's 12 dp).
            .padding(.top, classicLayoutOn ? 12 + topBarClearance : 16 + topBarClearance)
            // Classic places floating Play + activity chip below the cards; the radial launcher +
            // mode strip sit over the legacy list bottom.
            .padding(.bottom, classicLayoutOn ? 110 : 340)
        }
        .id(scrollToTopRequest)
        .scrollIndicators(.hidden)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        // Build 142: the This week sheet replaces the 1 to 7 popup (Product 28 Dec, as Android #122).
        .weekSummarySheet(
            isPresented: $showGoalSheet,
            dark: colorScheme == .dark,
            model: {
                WeekSheetModel.make(currentWeek: summary?.currentWeek, goal: classicWeekGoal,
                                    unit: unitSettings.unit)
            },
            onSelectGoal: { onSelectWeekGoal?($0) }
        )
    }

    @ViewBuilder
    private func classicCardView(
        _ card: ClassicHomeCards.Card,
        summary: HomeDashboardSummary,
        snapshot: GamificationSnapshot,
        model: ClassicHomeCards
    ) -> some View {
        switch card {
        case .thisWeek:
            ClassicThisWeekCard(
                summary: summary,
                thisWeek: model.thisWeek,
                hasSampleRide: hasSampleRide,
                unit: unitSettings.unit,
                onTapGoalRing: onSelectWeekGoal != nil ? { showGoalSheet = true } : nil
            )
        case .level:
            ClassicLevelCard(
                snapshot: snapshot,
                level: model.level,
                onOpenProgress: onOpenGamification
            )
        case .lastTrip:
            if let recent = summary.latestActivity {
                ClassicLastTripCard(
                    recent: recent,
                    routePoints: routePoints,
                    dateText: model.lastTripDate,
                    unit: unitSettings.unit,
                    onOpen: { onOpenRecent(recent) },
                    onOpenHistory: onOpenHistory
                )
            }
        case .recap:
            if let onOpenRecap, classicRecapReady {
                ClassicRecapCard(onOpenRecap: onOpenRecap, onClose: onCloseRecap)
            }
        case .liveRide:
            ClassicLiveRideCard(
                liveRideActive: liveRideActive ?? liveSharingActive,
                countsLine: liveRideCountsLine,
                onOpenLiveRide: onOpenLiveSharing
            )
        case .liveShareAndGroups:
            actionCards
        }
    }

    @ViewBuilder
    private var contextualCard: some View {
        if syncNeedsAction {
            Button(action: onOpenHistory) {
                DashboardCard {
                    Label(
                        LocalizationHelper.localized("Some history could not sync. Open History to retry."),
                        systemImage: "icloud.slash"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
        } else if isOffline {
            DashboardCard {
                Label(
                    LocalizationHelper.localized("Your dashboard and recording stay available offline."),
                    systemImage: "checkmark.shield"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            EmptyView()
        }
    }

    /// TASK-468: Android's dashboard shows the Live ride card in place of Live sharing + Ride
    /// together with `rx_live_ride` on, in the older layout too.
    @ViewBuilder
    private var legacyLiveCards: some View {
        if rxLiveRide {
            ClassicLiveRideCard(
                liveRideActive: liveRideActive ?? liveSharingActive,
                countsLine: liveRideCountsLine,
                onOpenLiveRide: onOpenLiveSharing
            )
        } else {
            actionCards
        }
    }

    /// TASK-254, shvm: group rides are entered from Home, not only from a tab most riders never
    /// open.
    ///
    /// The entry point was the whole problem. Creating or joining lived behind the Community tab,
    /// which a rider has no reason to visit until they already know the feature exists — so the
    /// feature was gated on discovering the feature.
    ///
    /// **The tab stays**, on shvm's call and rightly: TASK-232 gave Community real content, the
    /// rider's own group rides, and removing it would orphan that. Card is the entry point, tab is
    /// the destination; whether the tab still earns its place is a question for usage data later.
    ///
    /// The Create and Join *sheets* are not duplicated here — they stay on Community, and this only
    /// records which one was asked for. Two implementations of a consent-bearing sheet is exactly
    /// how the two drift apart.
    ///
    /// The privacy sentence is not decoration: `COMMUNITY_REDESIGN_SPEC.md` §2.3 keeps it at full
    /// prominence because it is the reason people trust this feature, so the entry point carries it
    /// rather than making the promise only where the rider has already committed.
    @ViewBuilder
    private var actionCards: some View {
        VStack(spacing: 10) {
            if dynamicTypeSize >= .accessibility1 {
                VStack(spacing: 12) {
                    groupRideCard
                    liveSharingCard
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    groupRideCard
                    liveSharingCard
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            if let onManageWatchers {
                TrustedWatchersShortcutRow(
                    trustedWatcherCount: trustedWatcherCount,
                    onManageWatchers: onManageWatchers
                )
            }
        }
    }

    @ViewBuilder
    private var liveSharingCard: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Image(systemName: "location.circle")
                        .font(.system(size: 36)).foregroundStyle(BrandColor.primary)
                        .accessibilityHidden(true)

                    Spacer(minLength: 0)

                    if !liveSharingActive {
                        Button {
                            showLiveSharingInfo.toggle()
                        } label: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(LocalizationHelper.localized("How live sharing works"))
                        // Same treatment as the group card's explainer, for the same reason:
                        // these two cards share an HStack and size to the taller one, so an
                        // inline paragraph here would stretch Ride together beside it.
                        .popover(isPresented: $showLiveSharingInfo) {
                            Text(LocalizationHelper.localized(
                                "Anyone with the link sees your location while you are recording. The link expires when the session does, and only you can start or stop it."
                            ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 250, alignment: .leading)
                            .padding(16)
                            .presentationCompactAdaptation(.popover)
                        }
                    }
                }
                .frame(minHeight: 44)

                Text(LocalizationHelper.localized("Live sharing"))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button(action: onOpenLiveSharing) {
                    Text(LocalizationHelper.localized(liveSharingActive ? "Manage" : "Share Live Location"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel(LocalizationHelper.localized(
                    liveSharingActive ? "Manage live sharing" : "Share Live Location"
                ))
            }
            .frame(maxWidth: .infinity, minHeight: 152, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var groupRideCard: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Image(systemName: "person.2.circle")
                        .font(.system(size: 36)).foregroundStyle(BrandColor.primary)
                        .accessibilityHidden(true)

                    Spacer(minLength: 0)

                    if !groupActive {
                        Button {
                            showHowItWorks.toggle()
                        } label: {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel(LocalizationHelper.localized("How group rides work"))
                        // Anchored to the button rather than expanded inside the card. These two
                        // cards share an HStack, which sizes both to the taller one — so growing
                        // this card by a paragraph also grew Live sharing beside it, leaving a
                        // large empty gap in a card whose content had not changed at all.
                        //
                        // A popover also keeps the explanation next to the control that asked for
                        // it. `presentationCompactAdaptation(.popover)` stops iPhone promoting it
                        // to a sheet, which for two sentences is far heavier than the question.
                        .popover(isPresented: $showHowItWorks) {
                            Text(LocalizationHelper.localized(
                                "Everyone in the group sees everyone else while the group is live. Nobody sees where you have been, and nothing is saved."
                            ))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                            // A definite width, not a maximum. A popover sizes itself to its
                            // content's ideal size, and with only an upper bound the width stays
                            // indefinite, so the height is computed for fewer lines than actually
                            // render and the last line is clipped.
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: 250, alignment: .leading)
                            .padding(16)
                            .presentationCompactAdaptation(.popover)
                        }
                    }
                }
                .frame(minHeight: 44)

                Text(groupActive
                    ? "\(LocalizationHelper.localized("Group session active")) • "
                        + LocalizationHelper.formatted("%@ members", String(groupMemberCount))
                    : LocalizationHelper.localized("Ride together"))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button(action: groupActive ? onOpenGroupMap : onOpenCommunity) {
                    Text(LocalizationHelper.localized(groupActive ? "View live map" : "Open groups"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .frame(maxWidth: .infinity, minHeight: 152, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct TrustedWatchersShortcutRow: View {
    let trustedWatcherCount: Int
    let onManageWatchers: () -> Void

    private var labelText: String {
        trustedWatcherCount > 0
            ? LocalizationHelper.formatted("Watchers (%@)", String(trustedWatcherCount))
            : LocalizationHelper.localized("Trusted Watchers")
    }

    var body: some View {
        Button(action: onManageWatchers) {
            HStack(spacing: 10) {
                Image(systemName: "person.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(BrandColor.primary)
                    .accessibilityHidden(true)

                Text(labelText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(labelText)
    }
}

struct DashboardCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}

private struct EmptyDashboardCard: View {
    let hasSampleRide: Bool

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 13) {
                Label(
                    LocalizationHelper.localized("Private by default • Works offline"),
                    systemImage: "lock.shield"
                )
                .font(.headline)
                .foregroundStyle(BrandColor.primary)

                // TASK-225: two different empty states used to read as one. A rider whose only ride
                // is the seeded sample sees a ride in History and nothing here, which looks like
                // data loss; the card made it worse by describing what the dashboard is for rather
                // than why it is empty. The true first-run state — no rides at all — is unchanged.
                if hasSampleRide {
                    Text(LocalizationHelper.localized(
                        "The sample ride in History is for exploring. Your own rides fill this in."
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                preview("See weekly duration", icon: "chart.bar.fill")
                preview("See how this week compares", icon: "chart.line.uptrend.xyaxis")
                preview("Revisit recent routes", icon: "point.topleft.down.to.point.bottomright.curvepath")
                
                Text(LocalizationHelper.localized(
                    "Location is requested after Start so TrackMe can record your route."
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func preview(_ key: String, icon: String) -> some View {
        Label(LocalizationHelper.localized(key), systemImage: icon)
            .font(.subheadline)
    }
}

private struct WeeklySummaryCard: View {
    let summary: HomeDashboardSummary
    let unit: UnitSystem

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(LocalizationHelper.localized("This week"))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 20) { metrics }
                    VStack(alignment: .leading, spacing: 10) { metrics }
                }

                if summary.displayStreakWeeks > 1 {
                    Text(LocalizationHelper.formatted(
                        "%@-week streak",
                        String(summary.displayStreakWeeks)
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                WeeklyDurationChart(buckets: Array(summary.weeklyBuckets.suffix(4)))
            }
        }
    }

    @ViewBuilder
    private var metrics: some View {
        DashboardMetric(
            value: LocalizationHelper.formatted(
                "%@ activities",
                String(summary.currentWeek.activityCount)
            ),
            label: LocalizationHelper.localized("This week")
        )
        DashboardMetric(
            value: dashboardDuration(summary.currentWeek.activeDurationMillis),
            label: LocalizationHelper.localized("Duration")
        )
        
        if !summary.currentWeek.distanceByPersona.isEmpty {
            ForEach(summary.currentWeek.distanceByPersona, id: \.persona) { item in
                DashboardMetric(
                    value: UnitFormatter.distance(meters: item.distanceMeters, unit: unit),
                    label: LocalizationHelper.localized(item.persona.displayName)
                )
            }
        } else {
            DashboardMetric(
                value: UnitFormatter.distance(meters: 0.0, unit: unit),
                label: LocalizationHelper.localized("Distance")
            )
        }
    }
}

struct DashboardMetric: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct WeeklyDurationChart: View {
    let buckets: [HomeWeeklyBucket]

    private var normalizedBuckets: [HomeWeeklyBucket] {
        let missing = max(0, 4 - buckets.count)
        let empty = HomeWeeklyBucket(
            weekStartEpochDay: 0,
            activityCount: 0,
            distanceMeters: 0,
            activeDurationMillis: 0,
            distanceByPersona: []
        )
        return Array(repeating: empty, count: missing) + buckets
    }

    private var accessibilityText: String {
        let values = normalizedBuckets.map {
            dashboardDuration($0.activeDurationMillis)
        }
        return LocalizationHelper.formatted(
            "Four-week duration: %@, %@, %@, and %@",
            values[0], values[1], values[2], values[3]
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let maximum = max(1.0, normalizedBuckets.map { Double($0.activeDurationMillis) }.max() ?? 1.0)
            let gap: CGFloat = 12
            let width = max(4, (proxy.size.width - gap * 3) / 4)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(normalizedBuckets.enumerated()), id: \.offset) { index, bucket in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(BrandColor.primary.opacity(index == 3 ? 1 : 0.45))
                        .frame(
                            width: width,
                            height: max(3, proxy.size.height * Double(bucket.activeDurationMillis) / maximum)
                        )
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

private struct InsightCard: View {
    let insight: HomeInsight
    let unit: UnitSystem
    var onShareEarlyRoute: (UUID) -> Void = { _ in }

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 8) {
                Label(LocalizationHelper.localized("Insights"), systemImage: "lightbulb.max.fill")
                    .font(.headline)
                    .foregroundStyle(BrandColor.primary)
                Text(message).font(.body)
                Text(basis).font(.footnote).foregroundStyle(.secondary)
                if case let .earlyJourney(rideCount, _, _, latestLocalId, hasRoute) = insight,
                   rideCount <= 1, hasRoute {
                    Button {
                        onShareEarlyRoute(latestLocalId)
                    } label: {
                        Label(
                            LocalizationHelper.localized("Share Route Card"),
                            systemImage: "square.and.arrow.up"
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var message: String {
        switch insight {
        case let .returning(persona, inactiveDays):
            return LocalizationHelper.formatted(
                "Welcome back to %@ after %@ days.",
                LocalizationHelper.localized(persona.displayName),
                String(inactiveDays)
            )
        case let .periodComparison(metric, _, _, _, currentValue, comparisonValue, _):
            let metricStr = metric == .distance
                ? LocalizationHelper.localized("Distance")
                : LocalizationHelper.localized("Duration")
            let currentStr = metric == .distance
                ? UnitFormatter.distance(meters: currentValue, unit: unit)
                : dashboardDuration(Int64(currentValue))
            let comparisonStr = metric == .distance
                ? UnitFormatter.distance(meters: comparisonValue, unit: unit)
                : dashboardDuration(Int64(comparisonValue))
            return LocalizationHelper.formatted(
                "%@: %@ compared with %@",
                metricStr,
                currentStr,
                comparisonStr
            )
        case let .dominantPersona(persona, _, _, _, _):
            return LocalizationHelper.formatted(
                "%@ led your recent activities.",
                LocalizationHelper.localized(persona.displayName)
            )
        case let .earlyJourney(rideCount, totalDistanceMeters, latestPersona, _, _):
            let distStr = UnitFormatter.distance(meters: totalDistanceMeters, unit: unit)
            if rideCount <= 1 {
                return LocalizationHelper.formatted(
                    "First %1$@ saved (%2$@). 2 more trips unlock your weekly distance and pace trends.",
                    LocalizationHelper.localized(latestPersona.displayName),
                    distStr
                )
            } else {
                return LocalizationHelper.formatted(
                    "2 trips saved (%1$@ total). 1 more trip unlocks your personal trends and insights.",
                    distStr
                )
            }
        }
    }

    private var basis: String {
        switch insight {
        case let .periodComparison(_, _, current, comparison, _, _, _):
            return LocalizationHelper.localized("Based on comparable active weeks")
                + ": \(period(current)) · \(period(comparison))"
        case let .earlyJourney(rideCount, _, _, _, _):
            return LocalizationHelper.formatted(
                "%1$@ of 3 trips toward weekly insights",
                String(min(max(rideCount, 1), 2))
            )
        case .returning, .dominantPersona:
            return LocalizationHelper.localized("Based on your qualifying activity history")
        }
    }

    private func period(_ period: HomeInsightPeriod) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(
            from: HomeCalendar.date(fromEpochDay: period.startEpochDay),
            to: HomeCalendar.date(fromEpochDay: period.endEpochDay)
        )
    }
}

private struct RecentActivityCard: View {
    let recent: HomeRecentActivity
    let routePoints: [HomeDashboardRoutePoint]
    let unit: UnitSystem
    let onOpen: () -> Void
    let onOpenHistory: () -> Void

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(LocalizationHelper.localized("Recent activity"))
                    .font(.headline)

                Button(action: onOpen) {
                    HStack(spacing: 14) {
                        DashboardRouteThumbnail(points: routePoints)
                            .frame(width: 88, height: 88)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                LocalizationHelper.localized(recent.persona.displayName),
                                systemImage: recent.persona.systemImage
                            )
                            .font(.subheadline.bold())
                            Text(LocalizationHelper.mediumDateTime(startedAt, includeTime: false))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(
                                "\(UnitFormatter.distance(meters: recent.distanceMeters, unit: unit))"
                                    + " • \(dashboardDuration(recent.activeDurationMillis))"
                            )
                            .font(.subheadline)
                            Text(movementValue)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(LocalizationHelper.localized("Open activity details"))

                Button(LocalizationHelper.localized("View all history"), action: onOpenHistory)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .frame(minHeight: 44)
            }
        }
    }

    private var startedAt: Date {
        Date(timeIntervalSince1970: TimeInterval(recent.startedAtEpochMillis) / 1_000)
    }

    private var movementValue: String {
        if recent.persona == .walk || recent.persona == .run {
            return UnitFormatter.pace(mps: recent.avgSpeedMps, unit: unit)
        }
        return UnitFormatter.speed(mps: recent.avgSpeedMps, unit: unit)
    }
}

struct DashboardRouteThumbnail: View {
    let points: [HomeDashboardRoutePoint]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                if points.count < 2 {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .foregroundStyle(.secondary)
                } else {
                    Path { path in
                        let minLat = points.map(\.latitude).min() ?? 0
                        let maxLat = points.map(\.latitude).max() ?? 0
                        let minLng = points.map(\.longitude).min() ?? 0
                        let maxLng = points.map(\.longitude).max() ?? 0
                        let latSpan = max(0.001, maxLat - minLat)
                        let lngSpan = max(0.001, maxLng - minLng)
                        for (index, point) in points.enumerated() {
                            let x = 10 + (point.longitude - minLng) / lngSpan * (proxy.size.width - 20)
                            let y = 10 + (1 - (point.latitude - minLat) / latSpan) * (proxy.size.height - 20)
                            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(BrandColor.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
            }
        }
    }
}

struct DashboardPersonaPicker: View {
    let selectedPersona: RidePersona
    let onSelect: (RidePersona) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(RidePersona.allCases, id: \.self) { persona in
                Button {
                    onSelect(persona)
                    dismiss()
                } label: {
                    HStack {
                        Label(
                            LocalizationHelper.localized(persona.displayName),
                            systemImage: persona.systemImage
                        )
                        Spacer()
                        if persona == selectedPersona {
                            Image(systemName: "checkmark").foregroundStyle(BrandColor.primary)
                        }
                    }
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
            .navigationTitle(LocalizationHelper.localized("Change activity"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LocalizationHelper.localized("Close")) { dismiss() }
                }
            }
        }
    }
}

private struct DashboardCardMotionModifier: ViewModifier {
    let orderFromTop: Int
    let total: Int
    let isVisible: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let exitOrder = max(0, total - 1 - orderFromTop)
        let delay = Double(isVisible ? orderFromTop : exitOrder) * 0.04
        content
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible ? 0 : -72)
            .animation(
                reduceMotion
                    ? nil
                    : .timingCurve(0.4, 0, 0.2, 1, duration: 0.42).delay(delay),
                value: isVisible
            )
    }
}

private extension View {
    func dashboardCardMotion(
        orderFromTop: Int,
        total: Int,
        isVisible: Bool,
        reduceMotion: Bool
    ) -> some View {
        modifier(DashboardCardMotionModifier(
            orderFromTop: orderFromTop,
            total: total,
            isVisible: isVisible,
            reduceMotion: reduceMotion
        ))
    }
}

/// Also the World HUD's This week postcard (TASK-456), so both Homes say the same.
func dashboardDuration(_ millis: Int64) -> String {
    let minutesTotal = max(0, millis) / 60_000
    let hours = minutesTotal / 60
    let minutes = minutesTotal % 60
    if hours > 0 {
        return LocalizationHelper.formatted("%@h %@m", String(hours), String(minutes))
    }
    return LocalizationHelper.formatted("%@m", String(minutes))
}

private struct WatcherInboxBannerCard: View {
    let invite: WatcherInboxInvite
    let onWatch: () -> Void

    var body: some View {
        DashboardCard {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(BrandColor.cyanBright)
                    .accessibilityHidden(true)

                Text(LocalizationHelper.formatted("%@ is sharing their live location", invite.riderName))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(LocalizationHelper.localized("Watch Live"), action: onWatch)
                    .buttonStyle(.borderedProminent)
                    .lineLimit(1)
            }
        }
    }
}

private struct StandbyBannerCard: View {
    let onStop: () -> Void

    var body: some View {
        DashboardCard {
            HStack(spacing: 12) {
                Image(systemName: "pause.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(BrandColor.warning)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizationHelper.localized("Auto-trip standby active"))
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizationHelper.localized("Waiting for your next ride to auto-start (stops automatically after 2 hours)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(LocalizationHelper.localized("Stop standby"), action: onStop)
                    .buttonStyle(.bordered)
                    .lineLimit(1)
            }
        }
    }
}

private struct HandsFreeTipBannerCard: View {
    let onEnable: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        DashboardCard {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(BrandColor.primary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizationHelper.localized("Hands-free mode"))
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizationHelper.localized("Auto-stop trips indoors & auto-start when you head out"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onEnable) {
                    Text(LocalizationHelper.localized("Enable"))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LocalizationHelper.localized("Dismiss hands-free tip"))
            }
        }
    }
}
