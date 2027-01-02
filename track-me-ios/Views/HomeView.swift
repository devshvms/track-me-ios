import Combine
import SwiftUI
import UIKit
import MapKit
import StoreKit
import FirebaseAuth
import SwiftData

private struct LiveViewerSessionItem: Identifiable {
    let id: String
}

private struct ClassicHomeLifecycleModifier: ViewModifier {
    @Binding var classicWeekGoal: Int
    @Binding var classicLayoutOn: Bool
    let selectedRecentRideId: UUID?
    let onRefreshRecap: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: selectedRecentRideId) { _, newId in
                if newId == nil { onRefreshRecap() }
            }
            .onReceive(
                NotificationCenter.default.publisher(for: ClassicHomeLayout.didChangeWeeklyGoalNotification)
                    .receive(on: RunLoop.main)
            ) { _ in
                classicWeekGoal = ClassicHomeLayout.readWeeklyGoal()
            }
            .onReceive(
                NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)
                    .receive(on: RunLoop.main)
            ) { _ in
                classicWeekGoal = ClassicHomeLayout.readWeeklyGoal()
                classicLayoutOn = ClassicHomeLayout.isOn(
                    homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
                    forced: HomeViewStore().forced
                )
                onRefreshRecap()
            }
            .onAppear {
                classicWeekGoal = ClassicHomeLayout.readWeeklyGoal()
                classicLayoutOn = ClassicHomeLayout.isOn(
                    homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
                    forced: HomeViewStore().forced
                )
                onRefreshRecap()
            }
    }
}

struct HomeView: View {
    var onNavigateHistory: () -> Void = {}
    var onNavigateCommunity: () -> Void = {}
    var onNavigateSettings: () -> Void = {}
    /// TASK-456/461 (SCOPE_1.9.8 §6): Classic ("2026") or Gamified ("2027"), and whether the
    /// toggle shows (only while `rx_home_world` is on). Nil keeps today's Home exactly.
    var homeView: Binding<HomeViewKind>? = nil
    var showsHomeToggle: Bool = false
    var scrollToTopRequest: Int = 0
    /// TASK-226: bumped when the rider double-taps this tab. Pops back to the deck.
    var popToRootRequest: Int = 0

    @Bindable var trackingManager = TrackingManager.shared
    @Bindable private var dashboard = HomeDashboardRepository.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Query(filter: #Predicate<Ride> { !$0.isSynced && !$0.isSample && !$0.pendingDelete })
    private var unsyncedRides: [Ride]
    @State private var position: MapCameraPosition = .region(HomeMapCamera.neutralRegion)
    @State private var mapRegion: MKCoordinateRegion?
    /// §6.1.6 #28. Recomputed when the view appears rather than continuously: sunset moves by
    /// about a minute a day, and a timer for it would cost more than the fact is worth.
    @State private var minutesUntilSunset: Int?

    // §6.1.2 #10b — "This one takes you past Explorer."
    //
    // In-app only, and that is a design constraint rather than an implementation detail. Scenario 10
    // — the same sentence as a scheduled notification — was cut for implying "go exert yourself now,
    // because the app is counting". The moment this line can reach someone who has not opened the
    // app, it becomes that.
    @State private var startProximity: StartButtonProximity.Line?
    @SceneStorage("home.camera_follow_mode") private var cameraFollowMode = true
    @State private var hasFollowCameraPosition = false
    @State private var mapStyle: TrackMeMapStyle = .standard
    @Namespace private var mapScope

    @Bindable var networkMonitor = NetworkMonitor.shared
    @ObservedObject private var unitSettings = UnitSettings.shared
    @State private var liveSharingManager = LiveSharingManager.shared
    @State private var showHomeSharing = false
    @Bindable private var groupRide = GroupRideManager.shared
    @Bindable private var trustedWatchers = TrustedWatchersManager.shared
    @Environment(\.openURL) private var openURL
    @State private var liveShareSharePayload: LiveShareSharePayload?
    /// TASK-468: the share items for an open Live ride sheet, which presents them itself.
    @State private var liveRideSharePayload: ShareSheetPayload?
    /// TASK-468 E1: "Watch-only link created" waits for the share sheet to close, which hid it.
    @State private var pendingWatchOnlyNotice = false
    @State private var pendingAutoShareOnLinkReady: Bool = false
    @State private var isCreatingWatcherInvite: Bool = false
    @State private var showGroupSheet = false
    @State private var selectedGroupMember: GroupWire.MemberPosition?
    @State private var explicitGroupMap = false
    /// TASK-474 (§14.1): in a group live ride the ride camera switches between you (A) and every
    /// rider within 3 km (B) every 5 s; the GPS button jumps to the other view.
    @State private var groupCameraView: LiveRideGroupView = .you
    @State private var groupCameraTaps = 0
    @State private var selectedDashboardPersona = DashboardPersonaPreference.selected()
    @State private var dashboardSelectionCameFromPicker = false
    @State private var showDashboardPersonaPicker = false
    @State private var selectedRecentRideId: UUID?
    @State private var exportRide: Ride?
    @State private var showGamificationCollection = false
    /// TASK-458: the World's postcards, kept current with the summary and the store.
    @State private var worldPostcards: [PostcardState] = []
    @State private var worldPostcardTargets: [String] = []
    @State private var openWorldPostcard: PostcardState?
    @State private var openAlbumAfterPostcard = false
    /// The one-time "Try the 2027 home" hint went away this session (§6).
    @State private var tryHintDismissed = false
    @State private var classicWeekGoal: Int = ClassicHomeLayout.readWeeklyGoal()
    @State private var showWorldWeekSheet = false
    @State private var classicLayoutOn: Bool = ClassicHomeLayout.isOn(
        homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
        forced: HomeViewStore().forced
    )
    @State private var classicRecapPeriod: ClassicRecapPeriod? = nil
    @State private var classicRecapBoundaryTask: Task<Void, Never>? = nil
    @State private var didTrackDashboardEntry = false
    @State private var trackedInsightValue: String?
    @State private var groupClockTick = StatusAge.elapsedMillis()
    // B1: durable one-shot post-ride reveal, surfaced once on Home.
    @Bindable var revealCoordinator = RevealCoordinator.shared
    // B4: system in-app review request (self-gated by ReviewPromptPolicy).
    @Environment(\.requestReview) private var requestReview
    @Environment(\.colorScheme) private var colorScheme

    @State private var rideStartLaunch = RideStartLaunchState()
    @State private var isRadialInteractionActive = false
    @State private var isModeStripExpanded = false
    @State private var didInteractWithModeStripThisSession = false
    @State private var showDiscardRideDialog = false
    @State private var stopControlResetToken: Int = 0
    @State private var showFullRideHudForPrimaryShare = false
    @State private var pendingDirectShareDuration: Int?
    @State private var pendingDirectShareNotifyOnEnd: Bool = true
    @State private var activeWatcherInvitePrompt: ParsedWatcherInviteLink?
    @State private var activeViewerSession: LiveViewerSessionItem?
    @State private var mapGeometryGate = VisibleMapGeometryGate<CLLocationCoordinate2D>()
    @State private var displayTrackCoordinates: [CLLocationCoordinate2D] = []
    @AppStorage(OnboardingGate.stateKey) private var onboardingStateRaw = OnboardingState.legacy.rawValue
    @AppStorage(OnboardingGate.startHintSeenKey) private var legacyStartHintSeen = false
    @AppStorage("autoTripChainingEnabled") private var autoTripChainingEnabled: Bool = false
    @AppStorage("autoEndDwellMinutes") private var autoEndDwellMinutes: Int = 10
    @AppStorage("autoTripChainingTipDismissed") private var autoTripChainingTipDismissed: Bool = false
    @Bindable private var broadcasts = BroadcastStore.shared

    private var presentationMode: HomePresentationMode {
        HomePresentationModePolicy.resolve(
            isTrackingIdle: trackingManager.state == .idle,
            explicitGroupMap: explicitGroupMap
        )
    }

    private var isMapInteractive: Bool { presentationMode != .idleDashboard }

    /// Gamified Home shows the World only while idle; a ride in progress keeps today's map, and
    /// standby or a watcher's invitation keeps the deck that acts on them.
    private var showsWorld: Bool {
        HomeViewChoice.showsWorld(gamified: homeView?.wrappedValue == .gamified,
                                  idleDashboard: presentationMode == .idleDashboard,
                                  trackingIdle: trackingManager.state == .idle,
                                  worldAvailable: Self.worldCatalog != nil,
                                  standbyActive: trackingManager.isStandbyActive,
                                  watcherInvite: trustedWatchers.inboxInvite != nil,
                                  liveRideOn: liveRideOn)
    }

    private var showsTryHint: Bool {
        let store = HomeViewStore()
        return !tryHintDismissed && HomeViewChoice.showsTryHint(
            cohort: store.cohort, hintShown: store.tryHintShown,
            view: homeView?.wrappedValue ?? .classic, toggleShown: showsHomeToggle)
    }

    private func dismissTryHint() {
        // Animated, because the cards move up into the space the bubble kept free.
        if reduceMotion {
            tryHintDismissed = true
        } else {
            withAnimation(.easeOut(duration: 0.25)) { tryHintDismissed = true }
        }
        HomeViewStore().markTryHintShown()
    }

    private static let worldCatalog: WorldCatalog? = try? WorldCatalog.bundled()

    private var worldModel: WorldHomeModel? {
        guard let catalog = Self.worldCatalog else { return nil }
        let summary = dashboard.summary
        return WorldHomeModel.make(
            gamificationMillis: summary?.gamificationActiveDurationMillis ?? 0,
            week: WorldWeekNumbers(
                trips: summary?.currentWeek.activityCount ?? 0,
                distanceMeters: summary?.currentWeek.distanceMeters ?? 0,
                activeMillis: summary?.currentWeek.activeDurationMillis ?? 0
            ),
            weekGoal: classicWeekGoal,
            lastTrip: summary?.latestActivity.map {
                WorldLastTrip(persona: $0.persona, distanceMeters: $0.distanceMeters,
                              startedAt: Date(timeIntervalSince1970: TimeInterval($0.startedAtEpochMillis) / 1000))
            },
            unit: UnitSettings.shared.unit,
            catalog: catalog,
            lastTripKickerFormat: WorldStrings.text("hud_last_trip_kicker"),
            // The same recap card as Classic, only while that recap is new (Product 28 Dec 08:06).
            topCard: classicRecapPeriod.map { _ in .recap() }
        )
    }

    private func refreshClassicRecapReady() {
        let rxRecapEnabled = FeatureFlagsManager.shared.isEnabled(.rxRecap)
        classicRecapPeriod = ClassicRecapAvailability.visibleOnHome(
            ClassicRecapAvailability.readyPeriod(
                classicLayoutOn: classicLayoutOn,
                rxRecapEnabled: rxRecapEnabled,
                context: modelContext
            ),
            closedKey: RecapPreferences().homeCardClosed
        )
        classicRecapBoundaryTask?.cancel()
        classicRecapBoundaryTask = nil
        guard classicLayoutOn && rxRecapEnabled else { return }
        let now = Date()
        let waitSeconds = max(1, ClassicRecapAvailability.nextRefreshBoundary(after: now).timeIntervalSince(now))
        classicRecapBoundaryTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(waitSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            refreshClassicRecapReady()
        }
    }

    @ViewBuilder
    private var homeViewToggle: some View {
        if showsHomeToggle, let homeView {
            HomeViewToggle(selection: homeView, usesLightStyle: !showsWorld)
        }
    }

    @State private var worldScreen: WorldFullScreen?
    /// The recap the 2027 recap card opens in full-screen History.
    @State private var worldRecapPeriod: RecapPeriod?

    /// Classic's dock and the 2027 row start a ride the same way: the chosen activity, at once.
    private func startFromDock() {
        legacyStartHintSeen = true
        let method = dashboardSelectionCameFromPicker ? "persona_picker" : "primary"
        TelemetryManager.shared.trackActivityStartCTATapped(persona: selectedDashboardPersona, method: method)
        dashboardSelectionCameFromPicker = false
        trackingManager.startTracking(persona: selectedDashboardPersona)
    }

    /// 2027 Home's bottom row as on `Gamified.jpg` (shvm 26 Dec 15:23, item 4): the activity chip,
    /// right-aligned in the left column, opens the activity sheet; play (84) sits in the exact
    /// centre. `WorldHudView.bottomRow` lays out the three columns and the 14 pt gap.
    private var worldActivityChip: some View {
        Button { showDashboardPersonaPicker = true } label: {
            HStack(spacing: 6) {
                Image(systemName: selectedDashboardPersona.systemImage)
                    .font(.subheadline.weight(.semibold))
                Text(LocalizationHelper.localized(selectedDashboardPersona.displayName))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(WorldHudStyle.glass, in: Capsule())
            .overlay(Capsule().stroke(WorldHudStyle.hairline, lineWidth: 1))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizationHelper.localized(selectedDashboardPersona.displayName))
    }

    private var worldStartButton: some View {
        Button(action: startFromDock) {
            Image(systemName: "play.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(WorldHudStyle.ink)
                .offset(x: 3)
                .frame(width: 84, height: 84)
                .background(WorldHudStyle.cyan, in: Circle())
                .background(Circle().fill(WorldHudStyle.cyan.opacity(0.25)).frame(width: 108, height: 108))
                .shadow(color: WorldHudStyle.cyan.opacity(0.35), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizationHelper.localized("Start"))
        .overlay(alignment: .top) { worldStartHints.fixedSize().offset(y: -46) }
    }

    /// The sunset and nearby-level hints, kept from the old stack, in a glass pill above play.
    @ViewBuilder
    private var worldStartHints: some View {
        let lines = [
            minutesUntilSunset.map { LocalizationHelper.formatted("Sunset in %@ min", String($0)) },
            startProximity.map { LocalizationHelper.formatted("This one takes you past %@.", $0.levelName) },
        ].compactMap { $0 }
        if !lines.isEmpty {
            VStack(spacing: 2) {
                ForEach(lines, id: \.self) { Text(verbatim: $0) }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(WorldHudStyle.glass, in: Capsule())
        }
    }

    /// 2027's recap card: History opens full screen (2027 has no tab bar) with the recap sheet on
    /// that period, and the card closes for that recap, as Classic's does when opened.
    private func openWorldRecap() {
        guard let period = classicRecapPeriod?.toRecapPeriod,
              FeatureFlagsManager.shared.isEnabled(.rxRecap) else { return }
        closeClassicRecap()
        TelemetryManager.shared.trackRecap(RecapTelemetry.opened(period, source: .history))
        worldRecapPeriod = period
        worldScreen = .history
    }

    /// Both Homes' This week sheet: each − or + saves the goal and sends `weekly_goal_set`.
    private func selectWeekGoal(_ nextGoal: Int) {
        let saved = ClassicHomeLayout.saveWeeklyGoal(nextGoal)
        classicWeekGoal = saved
        TelemetryManager.shared.trackWeeklyGoalSet(goal: saved)
    }

    /// Opened or closed with its X: Home shows this recap no more (Product 28 Dec, as Android #121).
    private func closeClassicRecap() {
        guard let period = classicRecapPeriod,
              let key = ClassicRecapAvailability.homeCardKey(period: period) else { return }
        RecapPreferences().closeHomeCard(key)
        classicRecapPeriod = nil
    }

    @ViewBuilder
    private var worldLayer: some View {
        if let model = worldModel,
           let options = WorldInitOptions.forApp(reduceMotion: reduceMotion, displayScale: displayScale) {
            WorldHomeScreen(
                controller: WorldHostController(initOptions: options),
                model: model,
                // shvm 26 Dec 15:23 (item 1): 2027 has no tab bar anywhere, so History and
                // Settings open full screen with a back arrow instead of switching tabs.
                actions: WorldHudActions.home(openProgress: openLevelBadge,
                                              openHistory: { worldScreen = .history },
                                              openSettings: { worldScreen = .settings },
                                              openWeek: { showWorldWeekSheet = true },
                                              openTopCard: openWorldRecap,
                                              closeTopCard: closeClassicRecap),
                postcardTargets: worldPostcardTargets,
                hasNewPostcard: !Postcards.unseenUnlocked(worldPostcards).isEmpty,
                liveInvite: liveRideOn ? trustedWatchers.inboxInvite : nil,
                onWatchLiveInvite: watchLiveInvite,
                toggle: { homeViewToggle },
                activityChip: { worldActivityChip },
                startControl: { worldStartButton }
            )
            .transition(.opacity)
            // The world is always dark, so its This week sheet is too (as Android #122).
            .weekSummarySheet(
                isPresented: $showWorldWeekSheet,
                dark: true,
                model: {
                    WeekSheetModel.make(currentWeek: dashboard.summary?.currentWeek, goal: classicWeekGoal,
                                        unit: unitSettings.unit)
                },
                onSelectGoal: selectWeekGoal
            )
            .onAppear(perform: refreshWorldPostcards)
            .onReceive(NotificationCenter.default.publisher(for: PostcardStore.didChangeNotification)) { _ in
                refreshWorldPostcards()
            }
        }
    }

    /// The level badge opens the newest unopened postcard, else the progress collection (Android's).
    private func openLevelBadge() {
        guard let newest = Postcards.unseenUnlocked(worldPostcards).last else {
            showGamificationCollection = true
            return
        }
        openWorldPostcard = newest
    }

    private func refreshWorldPostcards() {
        guard FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
              let summary = dashboard.summary,
              let checkpoints = Self.worldCatalog?.checkpoints else {
            worldPostcards = []
            worldPostcardTargets = []
            return
        }
        let store = PostcardStore()
        let progressMinutes = PostcardStore.worldMinutes(gamificationMillis: summary.gamificationActiveDurationMillis)
        // Only the newest already-unlocked postcard starts as New (as Android #118).
        store.seedSeenIfNeeded(checkpoints: checkpoints, progressMinutes: progressMinutes)
        let states = Postcards.derive(
            checkpoints: checkpoints,
            progressMinutes: progressMinutes,
            seenIds: store.seenIds(),
            unlockDates: store.unlockDates()
        )
        worldPostcards = states
        // The bundled pictures cover every place: the live World frames only the newest one, so a
        // returning rider's first World isn't a burst of snapshots (as Android #118).
        worldPostcardTargets = states.filter { $0.unlocked && !store.hasPicture($0.id) }.suffix(1).map(\.id)
    }

    /// Height of the controls drawn over the bottom of the map, so Apple's attribution sits above it.
    @State private var bottomChromeHeight: CGFloat = 0

    var body: some View {
        NavigationStack {
        ZStack(alignment: .bottom) {
            if showsWorld {
                // TASK-456: Gamified Home, the World with its HUD; Start inside it is today's.
                worldLayer
            } else {
            if classicLayoutOn && presentationMode == .idleDashboard {
                // `#artboard-Main` (shvm 26 Dec 06:28): Classic Home uses a plain adaptive
                // background with no map and no logo/attribution strip above the tabs.
                (colorScheme == .dark ? Color(hex: 0x0E141C) : Color(hex: 0xF5F8FB))
                    .ignoresSafeArea()
            } else {
                mapLayer

                // TASK-446: the idle fade, as a scrim over a full-strength map rather than the map's
                // own opacity and blur, so Apple's attribution at the bottom is never faded.
                HomeIdleMapScrim(isIdle: presentationMode == .idleDashboard, reduceMotion: reduceMotion)

                HomeMapScrim(mode: presentationMode, reduceMotion: reduceMotion)
            }

            dashboardLayer
            }

            // Top UI (Map status pills + map controls on right)
            VStack(spacing: 8) {
                if presentationMode == .explicitGroupMap && groupRide.state.isActive {
                    let presencePill = groupRide.presencePill(nowElapsedMillis: groupClockTick)
                    GroupPresencePillView(
                        pill: presencePill,
                        onOpenCommunity: { openGroupPillTarget() },
                        onClearStatus: { groupRide.clearStatus() }
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 50)
                    .onChange(of: presencePill, initial: true) { _, current in
                        groupRide.observePresencePill(current, nowElapsedMillis: groupClockTick)
                    }
                }

                if presentationMode == .activeTrackingMap {
                    HStack(alignment: .top, spacing: 12) {
                        ActiveRideMapStatusColumn(
                            model: activeMapStatusModel,
                            onTapErrorPill: openAppSettings,
                            onTapLiveChip: handleTapLiveChip
                        )

                        VStack(spacing: 16) {
                            MapStyleMenu(selection: $mapStyle) {
                                Image(systemName: "map")
                                    .trackMeMapControlStyle()
                            }

                            Button {
                                Haptics.selection()
                                tapRideLocate()
                            } label: {
                                // B: the board's blue viewfinder with a centre dot (RideGroup).
                                Group {
                                    if groupCameraOn && groupCameraView == .group {
                                        Image(systemName: "dot.viewfinder").foregroundStyle(Color(hex: 0x29B6F6))
                                    } else {
                                        Image(systemName: "scope")
                                    }
                                }
                                .trackMeMapControlStyle()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(groupCameraHasGroup
                                ? LiveRideGroupCamera.accessibilityLabel(current: groupCameraView)
                                : LocalizationHelper.localized("Center on my location"))

                            // TASK-238 (iOS half, shvm 2026-08-27): no compass button here. It was the
                            // third control in this stack and duplicated MapKit's own, which this map
                            // still gets — no `.mapControls { }` suppresses the defaults, so the built-in
                            // compass appears whenever the map is rotated off north. The hand-placed one
                            // showed for the whole ride, including north-up, which is exactly when a
                            // compass says nothing. Same reasoning as the Android removal.

                            groupMapFloatingButton
                        }
                        .padding(.trailing, 4)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 50)
                    .onChange(of: trackingManager.isGpsLostWarningActive, initial: true) { _, active in
                        if active {
                            AccessibilityNotification.Announcement(
                                LocalizationHelper.localized("GPS signal lost")
                            ).post()
                        }
                    }
                    .onChange(of: trackingManager.state == .storageLow, initial: true) { _, low in
                        if low {
                            AccessibilityNotification.Announcement(
                                LocalizationHelper.localized("Storage almost full. Free space to resume.")
                            ).post()
                        }
                    }
                }

                if let notice = groupRide.endNotice {
                    HStack(spacing: 10) {
                        Image(systemName: "person.2.slash")
                        Text(groupEndNoticeText(notice))
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Button(LocalizationHelper.localized("OK")) {
                            groupRide.acknowledgeEndNotice()
                        }
                        .font(.subheadline.bold())
                    }
                    .foregroundStyle(.primary)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 12)
                    .padding(.top, GroupEndNoticeLayout.topClearance(
                        toggleShown: showsHomeToggle,
                        idleHome: presentationMode == .idleDashboard,
                        world: showsWorld,
                        tryHintShown: showsTryHint))
                    .accessibilityElement(children: .combine)
                }

                Spacer()
            }

            if presentationMode == .explicitGroupMap {
                VStack {
                    HStack {
                        Button {
                            explicitGroupMap = false
                        } label: {
                            Label(
                                LocalizationHelper.localized("Dashboard"),
                                systemImage: "chevron.left"
                            )
                            .trackMeMapControlStyle()
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(LocalizationHelper.localized("Return to Home dashboard"))
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 50)
                    Spacer()
                }
            }

            if !showsWorld {
            VStack(spacing: 10) {
                if trackingManager.state == .idle {
                    idleControlsView
                } else {
                    if groupRide.state.isActive && presentationMode == .activeTrackingMap {
                        let presencePill = groupRide.presencePill(nowElapsedMillis: groupClockTick)
                        GroupPresencePillView(
                            pill: presencePill,
                            onOpenCommunity: { openGroupPillTarget() },
                            onClearStatus: { groupRide.clearStatus() }
                        )
                        .onChange(of: presencePill, initial: true) { _, current in
                            groupRide.observePresencePill(current, nowElapsedMillis: groupClockTick)
                        }
                    }
                    activeHUDView
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, trackingManager.state == .idle
                ? (classicLayoutOn && !showsWorld && presentationMode != .idleDashboard ? HomeIdleBackdrop.attributionStrip + 6 : 12)
                : 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomChromeHeight = $0 }
            .animation(
                reduceMotion ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: 0.3),
                value: presentationMode
            )
            }

            // TASK-461 (§6): the 📊 | 🌍 toggle, top centre on Classic's idle Home too.
            if showsHomeToggle && !showsWorld && presentationMode == .idleDashboard {
                VStack(spacing: 6) {
                    homeViewToggle.padding(.top, 8)
                    if showsTryHint {
                        let hint = WorldStrings.text("worldTryHome") ?? "Try the 2027 home"
                        Button {
                            homeView?.wrappedValue = .gamified
                            dismissTryHint()
                        } label: {
                            Text(verbatim: "\(HomeViewToggle.title(for: .gamified)) \(hint)")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(.thinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(hint)
                        .accessibilityIdentifier("home_view_try_hint")
                        .transition(.opacity)
                        .task {
                            try? await Task.sleep(for: .seconds(HomeViewChoice.tryHintSeconds))
                            if !Task.isCancelled { dismissTryHint() }
                        }
                    }
                    Spacer()
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: showsWorld)
        .sheet(item: $liveShareSharePayload) { payload in
            ShareSheet(activityItems: payload.activityItems)
        }
        .sheet(isPresented: $showHomeSharing) {
            // TASK-468: with Live ride on, the same entry points open its share sheet (Android's
            // HomeScreen swaps `showHomeSharing` the same way).
            if liveRideOn {
                liveRideShareSheet
            } else {
            LiveShareSetupSheet(
                liveSharingManager: liveSharingManager,
                trustedWatchers: trustedWatchers.watchers,
                isAuthenticated: Auth.auth().currentUser != nil,
                groupActive: groupRide.state.isActive,
                onDismiss: { showHomeSharing = false },
                onStartDirectShare: { durationMinutes in
                    TelemetryManager.shared.trackDirectLiveShareTappedHome()
                    launchDirectLiveShare(durationMinutes: durationMinutes)
                },
                onStopShare: {
                    liveSharingManager.stopSession()
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Live sharing stopped"),
                        style: .info
                    )
                },
                onShareLink: shareLiveShareLink,
                onCopyLink: copyLiveShareLink,
                onInviteWatcher: shareWatcherInviteLink,
                onToggleWatcherAutoNotify: { uid, enabled in
                    Task {
                        let ok = await trustedWatchers.setAutoNotify(watcherUid: uid, enabled: enabled)
                        if !ok {
                            ToastManager.shared.show(
                                message: LocalizationHelper.localized("Could not update watcher notification setting."),
                                style: .error
                            )
                        }
                    }
                },
                onRemoveWatcher: { uid in
                    Task {
                        let ok = await trustedWatchers.removeWatcher(watcherUid: uid)
                        if !ok {
                            ToastManager.shared.show(
                                message: LocalizationHelper.localized("Could not remove trusted watcher."),
                                style: .error
                            )
                        }
                    }
                },
                onStartDirectShareWithAssurance: { durationMinutes, notifyWatchersOnEnd in
                    TelemetryManager.shared.trackDirectLiveShareTappedHome()
                    launchDirectLiveShare(
                        durationMinutes: durationMinutes,
                        notifyWatchersOnEnd: notifyWatchersOnEnd
                    )
                }
            )
            }
        }
        // TASK-468 (Gemini's nit): a share item left from a closed Live ride sheet must not open
        // the system share sheet the next time it shows.
        .modifier(ClearsOnDismiss(isPresented: showHomeSharing, item: $liveRideSharePayload))
        .modifier(AfterShareSheetCloses(isClosed: liveRideSharePayload == nil && liveShareSharePayload == nil,
                                        pending: pendingWatchOnlyNotice, action: showWatchOnlyNotice))
        .sheet(isPresented: $showGroupSheet) {
            CommunityView()
        }
        .sheet(isPresented: $showDashboardPersonaPicker) {
            DashboardPersonaPicker(selectedPersona: selectedDashboardPersona) { persona in
                selectDashboardPersona(persona)
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $selectedGroupMember) { member in
            GroupMemberDetailSheet(
                member: member,
                name: groupRide.state.roster.first(where: { $0.uid == member.uid })?.displayName
                    ?? LocalizationHelper.localized("Rider"),
                status: groupStatus(for: member.uid)?.status,
                age: positionAgeBucket(member),
                isFresh: isGroupPositionFresh(member)
            )
        }
        .sheet(item: $revealCoordinator.pending, onDismiss: {
            // ANY dismissal — swipe-down (the invited path, we show a drag indicator),
            // interactive, or system — acknowledges the durable one-shot. The "Nice!" button
            // already calls consume(rideId:) below; this runs second there as a harmless
            // idempotent no-op. Mirrors Android's onDismissRequest → consume.
            revealCoordinator.acknowledgeDisplayed()
        }) { reveal in
            PostRideRevealView(
                reveal: reveal,
                onDismiss: {
                    revealCoordinator.consume(rideId: reveal.rideId)
                    // B4: dismissing a good-ride reveal is a peak moment — ask an eligible user to
                    // rate. Self-gated; Apple throttles on top. Never after error/discard.
                    Task {
                        let count = await RideStatsStore.shared.current().totalRides
                        if ReviewPrompter.shouldRequestAndRecord(goodRideCount: count) {
                            requestReview()
                        }
                    }
                },
                onShareCard: {
                    let id = reveal.rideId
                    revealCoordinator.consume(rideId: id)
                    if let uuid = UUID(uuidString: id), let r = ride(with: uuid) {
                        exportRide = r
                    }
                },
                onViewDetails: {
                    let id = reveal.rideId
                    revealCoordinator.consume(rideId: id)
                    if let uuid = UUID(uuidString: id) {
                        selectedRecentRideId = uuid
                    }
                },
                autoTripChainingEnabled: autoTripChainingEnabled,
                onEnableHandsFree: {
                    HandsFreePreferencesMigration.setHandsFreeEnabled(true)
                    TelemetryManager.shared.trackHandsFreeEnabled(
                        surface: "post_ride_reveal",
                        dwellMinutes: autoEndDwellMinutes
                    )
                }
            )
        }
        .sheet(item: $exportRide) { r in
            ExportPreviewView(
                ride: r,
                snapshotImage: nil,
                demoMode: false,
                onDemoSave: nil
            )
        }
        .sheet(item: $activeViewerSession) { (session: LiveViewerSessionItem) -> LiveSessionViewerView in
            LiveSessionViewerView(sessionId: session.id) {
                activeViewerSession = nil
            }
        }
        .alert("Location access needed", isPresented: $trackingManager.showLocationDeniedRecovery) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Not now", role: .cancel) { }
        } message: {
            Text("Location access is turned off for TrackMe. Turn it on in Settings to record a ride — your route always stays on your device first.")
        }
        .alert(
            LocalizationHelper.localized("Become a Trusted Watcher?"),
            isPresented: Binding(
                get: { activeWatcherInvitePrompt != nil },
                set: { presented in if !presented { activeWatcherInvitePrompt = nil } }
            )
        ) {
            Button(LocalizationHelper.localized("Accept")) {
                guard let invite = activeWatcherInvitePrompt else { return }
                activeWatcherInvitePrompt = nil
                Task {
                    let result = await trustedWatchers.acceptWatcherInvite(
                        code: invite.code,
                        inviterName: invite.inviterName
                    )
                    switch result {
                    case .success:
                        ToastManager.shared.show(
                            message: LocalizationHelper.localized("Added as a Trusted Watcher!"),
                            style: .success
                        )
                    case .failure(let error):
                        ToastManager.shared.show(
                            message: error.localizedDescription,
                            style: .error
                        )
                    }
                }
            }
            Button(LocalizationHelper.localized("Cancel"), role: .cancel) {
                activeWatcherInvitePrompt = nil
            }
        } message: {
            let name = activeWatcherInvitePrompt?.inviterName ?? LocalizationHelper.localized("this rider")
            Text(LocalizationHelper.formatted(
                "%@ invited you to receive live location push alerts when they share a ride.",
                name
            ))
        }
        .alert(
            LocalizationHelper.localized("Discard this ride?"),
            isPresented: $showDiscardRideDialog
        ) {
            if !autoTripChainingEnabled {
                Button(LocalizationHelper.localized("Discard & Auto-Start Next Trip")) {
                    if trackingManager.isCurrentRideAutoStarted {
                        TelemetryManager.shared.trackHandsFreeFalseStartAborted(
                            elapsedSeconds: Int(trackingManager.elapsedDurationInMillis / 1000),
                            distanceMeters: Int(trackingManager.totalDistance)
                        )
                    }
                    TelemetryManager.shared.trackRideStartAborted(method: .shortIndoorTest)
                    HandsFreePreferencesMigration.setHandsFreeEnabled(true)
                    TelemetryManager.shared.trackHandsFreeEnabled(
                        surface: "discard_dialog",
                        dwellMinutes: autoEndDwellMinutes
                    )
                    trackingManager.discardNearEmptyRideAndArmStandby()
                }
                Button(LocalizationHelper.localized("Just Discard"), role: .destructive) {
                    if trackingManager.isCurrentRideAutoStarted {
                        TelemetryManager.shared.trackHandsFreeFalseStartAborted(
                            elapsedSeconds: Int(trackingManager.elapsedDurationInMillis / 1000),
                            distanceMeters: Int(trackingManager.totalDistance)
                        )
                    }
                    TelemetryManager.shared.trackRideStartAborted(method: .shortIndoorTest)
                    trackingManager.stopTracking(discard: true)
                }
            } else {
                Button(LocalizationHelper.localized("Discard"), role: .destructive) {
                    if trackingManager.isCurrentRideAutoStarted {
                        TelemetryManager.shared.trackHandsFreeFalseStartAborted(
                            elapsedSeconds: Int(trackingManager.elapsedDurationInMillis / 1000),
                            distanceMeters: Int(trackingManager.totalDistance)
                        )
                    }
                    TelemetryManager.shared.trackRideStartAborted(method: .shortIndoorTest)
                    trackingManager.stopTracking(discard: true)
                }
            }
            Button(LocalizationHelper.localized("Save anyway")) {
                if liveSharingManager.isLiveSharePrimary {
                    TelemetryManager.shared.trackDirectLiveShareStoppedRide()
                }
                trackingManager.stopTracking(discard: false)
            }
            Button(LocalizationHelper.localized("Cancel"), role: .cancel) {
                stopControlResetToken += 1
            }
        } message: {
            Text(
                LocalizationHelper.localized(
                    autoTripChainingEnabled
                        ? "This ride did not record meaningful distance. You can discard it or save it anyway."
                        : "No movement detected (<50m). Testing indoors? Discard this test and turn on Hands-Free Auto-Start so TrackMe records automatically when you head out."
                )
            )
        }
        .onChange(of: showDiscardRideDialog) { wasPresented, isPresented in
            if isPresented && !autoTripChainingEnabled {
                TelemetryManager.shared.trackHandsFreeOfferShown(surface: "discard_dialog")
            } else if wasPresented && !isPresented && trackingManager.state != .idle {
                stopControlResetToken += 1
            }
        }
        // TASK-226: double-tapping the tab returns to the deck. Home's push is already
        // programmatic, so clearing the selection is the whole pop.
        .onChange(of: popToRootRequest) { _, _ in 
            selectedRecentRideId = nil 
            showGamificationCollection = false
        }
        .navigationDestination(item: $selectedRecentRideId) { rideId in
            if let ride = ride(with: rideId) {
                RideDetailView(ride: ride)
            } else {
                ContentUnavailableView(
                    LocalizationHelper.localized("Activity unavailable"),
                    systemImage: "clock.badge.exclamationmark"
                )
            }
        }
        .fullScreenCover(item: $worldScreen) { screen in
            switch screen {
            case .history:
                HistoryView(onBack: { worldScreen = nil; worldRecapPeriod = nil },
                            openRecapOnAppear: worldRecapPeriod)
            case .settings: SettingsView(onBack: { worldScreen = nil })
            }
        }
        .navigationDestination(isPresented: $showGamificationCollection) {
            if let summary = dashboard.summary {
                let facts = summary.toGamificationFacts()
                let snapshot = GamificationEngine.deriveSnapshot(facts: facts)
                GamificationCollectionScreen(
                    snapshot: snapshot,
                    achievements: summary.levelAchievements,
                    worldMinutes: PostcardStore.worldMinutes(gamificationMillis: summary.gamificationActiveDurationMillis),
                    latestPersona: summary.latestActivity?.persona
                )
            }
        }
        .fullScreenCover(item: $openWorldPostcard, onDismiss: {
            // "See all postcards": the album opens once the card has gone.
            if openAlbumAfterPostcard {
                openAlbumAfterPostcard = false
                showGamificationCollection = true
            }
        }) { postcard in
            PostcardDetailView(
                state: postcard,
                total: worldPostcards.count,
                store: PostcardStore(),
                persona: dashboard.summary?.latestActivity?.persona,
                onSeeAll: {
                    openAlbumAfterPostcard = true
                    openWorldPostcard = nil
                },
                onClose: { openWorldPostcard = nil }
            )
        }
        // TASK-456 (§6): Gamified Home hides the tab bar too; switching back brings it back.
        // One modifier for both: an inner .hidden loses to this one's .visible.
        .toolbar(presentationMode == .activeTrackingMap || showsWorld ? .hidden : .visible, for: .tabBar)
        .trackScreen("home")
        .task(id: groupRide.state.isActive && isMapInteractive) {
            guard groupRide.state.isActive && isMapInteractive else { return }
            while !Task.isCancelled {
                groupClockTick = StatusAge.elapsedMillis()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear {
            classicRecapBoundaryTask?.cancel()
            classicRecapBoundaryTask = nil
            rideStartLaunch.reset()
            didTrackDashboardEntry = false
            trackedInsightValue = nil
        }
        .onChange(of: trackingManager.points.count) { _, _ in
            refreshActiveMapGeometry(forceReturnFrame: false)
            updateFollowCamera()
        }
        .task(id: groupCameraKey) {
            // TASK-474: A, B, A, B… every 5 s while following; no one within 3 km keeps A.
            guard groupCameraKey.running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(LiveRideGroupCamera.switchInterval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                switchGroupCamera(to: groupCameraHasGroup ? groupCameraView.other : .you)
            }
        }
        .onChange(of: trackingManager.state) { oldState, newState in
            if oldState == .idle && newState != .idle {
                // A new/restored recording begins in follow mode. Once the
                // rider gestures, only the recenter control can re-arm it (§0.1).
                cameraFollowMode = true
                hasFollowCameraPosition = false
                updateFollowCamera()
                if let durationMinutes = pendingDirectShareDuration {
                    pendingDirectShareDuration = nil
                    let notifyOnEnd = pendingDirectShareNotifyOnEnd
                    startDirectLiveShareSession(durationMinutes: durationMinutes, notifyWatchersOnEnd: notifyOnEnd)
                }
            } else if oldState != .idle && newState == .idle {
                explicitGroupMap = false
                groupCameraView = .you
                showFullRideHudForPrimaryShare = false
                pendingDirectShareDuration = nil
                classicWeekGoal = ClassicHomeLayout.readWeeklyGoal()
                classicLayoutOn = ClassicHomeLayout.isOn(
                    homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
                    forced: HomeViewStore().forced
                )
                refreshClassicRecapReady()
                selectedDashboardPersona = DashboardPersonaPreference.selected()
                dashboardSelectionCameFromPicker = false
                dashboard.invalidate()
            }
        }
        .onChange(of: liveSharingManager.isActive) { _, isActive in
            if isActive, let link = liveSharingManager.shareLink {
                if pendingAutoShareOnLinkReady {
                    UIPasteboard.general.string = link
                    pendingAutoShareOnLinkReady = false
                    shareLiveShareLink()
                }
            } else if !isActive {
                pendingAutoShareOnLinkReady = false
            }
        }
        .onChange(of: liveSharingManager.shareLink) { _, newLink in
            if let link = newLink, liveSharingManager.isActive {
                if pendingAutoShareOnLinkReady {
                    UIPasteboard.general.string = link
                    pendingAutoShareOnLinkReady = false
                    shareLiveShareLink()
                }
            }
        }
        .onChange(of: trackingManager.showLocationDeniedRecovery) { _, denied in
            if denied {
                pendingDirectShareDuration = nil
            }
        }
        .onChange(of: trustedWatchers.pendingWatcherInvite, initial: true) { _, invite in
            guard invite != nil else { return }
            if let consumed = trustedWatchers.consumePendingWatcherInvite() {
                if Auth.auth().currentUser == nil {
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Sign in to accept this Trusted Watcher invite."),
                        style: .warning
                    )
                } else {
                    activeWatcherInvitePrompt = consumed
                }
            }
        }
        .onChange(of: trustedWatchers.pendingOpenSessionId, initial: true) { _, sessionId in
            guard sessionId != nil else { return }
            if let pending = trustedWatchers.consumePendingOpenSession() {
                let resolvedId = pending.shareUrl
                    .flatMap(URL.init(string:))
                    .flatMap(LiveShareLink.parseSessionURL)
                    ?? pending.sessionId
                activeViewerSession = LiveViewerSessionItem(id: resolvedId)
            }
        }
        .onChange(of: groupRide.mapFocusRequest) { _, _ in
            explicitGroupMap = true
            focusPendingGroupMember()
        }
        .onChange(of: groupRide.state.isActive) { _, isActive in
            if !isActive { explicitGroupMap = false }
        }
        .onChange(of: dashboard.summary, initial: true) { _, summary in
            refreshClassicRecapReady()
            dashboard.loadRoutePreview(for: summary?.latestActivity?.localId)
            trackDashboardEntryIfNeeded()
            // TASK-458 (§16): date the postcards a trip just unlocked. Only a resolved summary
            // counts, so a launch's empty first pass never looks like progress.
            if let summary, FeatureFlagsManager.shared.isEnabled(.rxHomeWorld),
               let checkpoints = Self.worldCatalog?.checkpoints {
                PostcardStore().noteProgress(
                    minutes: PostcardStore.worldMinutes(gamificationMillis: summary.gamificationActiveDurationMillis),
                    checkpoints: checkpoints
                )
            }
            refreshWorldPostcards()
            if let summary,
               QuickActivityModePolicy.shouldAutoExpand(
                   isSummaryResolved: true,
                   lifetimeActivityCount: summary.lifetimeActivityCount,
                   selectedPersona: selectedDashboardPersona,
                   hasInteractedThisSession: didInteractWithModeStripThisSession
               )
            {
                isModeStripExpanded = true
            }
        }
        .onChange(of: presentationMode) { _, _ in
            refreshActiveMapGeometry(forceReturnFrame: true)
            trackDashboardEntryIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in
            trackingManager.enforceStandbyExpiryIfNeeded()
            if phase == .active {
                refreshActiveMapGeometry(forceReturnFrame: true)
                dashboard.refreshOnForeground()
                refreshClassicRecapReady()
                trackDashboardEntryIfNeeded()
                Task { _ = await trustedWatchers.refreshInbox() }
            } else {
                classicRecapBoundaryTask?.cancel()
                classicRecapBoundaryTask = nil
                didTrackDashboardEntry = false
                trackedInsightValue = nil
            }
        }
        // §6.1.2 #10b. The answer depends on how long this rider typically rides *this* activity,
        // so switching persona at the start button has to re-ask the question — a line computed for
        // a walk and left on screen for a cycle is a prediction about the wrong ride.
        .onChange(of: selectedDashboardPersona) { _, persona in
            startProximity = RideHistoryProfileSource.startButtonProximityLine(
                context: modelContext,
                persona: persona
            )
        }
        .modifier(ClassicHomeLifecycleModifier(
            classicWeekGoal: $classicWeekGoal,
            classicLayoutOn: $classicLayoutOn,
            selectedRecentRideId: selectedRecentRideId,
            onRefreshRecap: refreshClassicRecapReady
        ))
        .onAppear {
            // §6.1.6 #28: computed from the fix iOS already has. No new request, no new
            // subscription, no new permission — reading `CLLocationManager.location` is free when
            // the app is already authorised, and nil when it is not, in which case nothing shows.
            if let here = trackingManager.cachedCoarseLocation {
                let now = Calendar.current.dateComponents([.hour, .minute], from: Date())
                minutesUntilSunset = SunsetCalculator.minutesUntilSunset(
                    latitude: here.latitude,
                    longitude: here.longitude,
                    dayOfYear: Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1,
                    minutesAfterLocalMidnightNow: (now.hour ?? 0) * 60 + (now.minute ?? 0),
                    utcOffsetMinutes: SunsetCalculator.utcOffsetMinutes()
                )
            }
            selectedDashboardPersona = DashboardPersonaPreference.selected()
            // §6.1.2 #10b. Purely local: a SwiftData read and two pure functions, no network and
            // no new permission.
            startProximity = RideHistoryProfileSource.startButtonProximityLine(
                context: modelContext,
                persona: selectedDashboardPersona
            )
            updateFollowCamera()
            trackDashboardEntryIfNeeded()
        }
    }
    }

    private var mapLayer: some View {
        Map(
            position: $position,
            interactionModes: isMapInteractive ? .all : [],
            scope: mapScope
        ) {
            homeMapContent
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            mapRegion = context.region
        }
        .mapStyle(mapStyle.mapKitStyle)
        .mapScope(mapScope)
        // MapKit's SwiftUI API does not expose a camera-move reason like
        // Maps Compose. These gestures are the public signal available on
        // iOS; programmatic follow/recenter changes do not clear the mode.
        .modifier(InteractiveHomeMapGestures(
            isEnabled: isMapInteractive,
            onGesture: clearCameraFollow
        ))
        // TASK-446: keeps Apple's Maps logo and Legal link above the ride HUD. MapKit lays its
        // attribution out inside the map's safe area, so padding the safe area moves it.
        .safeAreaPadding(.bottom, HomeMapAttributionInset.bottom(
            mode: presentationMode,
            bottomChromeHeight: bottomChromeHeight
        ))
        .ignoresSafeArea(edges: .top)
        .accessibilityLabel(LocalizationHelper.localized("Map"))
        .accessibilityHidden(!isMapInteractive)
    }

    private var dashboardLayer: some View {
        dashboardDeck
            // TASK-446: the legacy deck ends above the attribution strip, so no card covers Apple's
            // Maps logo or Legal link. Classic Home has no map or strip (`#artboard-Main`).
            .padding(.bottom, classicLayoutOn && !showsWorld ? 0 : HomeIdleBackdrop.attributionStrip)
    }

    private var dashboardDeck: some View {
        HomeDashboardDeck(
            summary: dashboard.summary,
            isReconciling: dashboard.isReconciling,
            hasSampleRide: dashboard.hasSampleRide,
            routePoints: dashboard.routePoints,
            groupActive: groupRide.state.isActive,
            groupMemberCount: groupRide.state.memberCount,
            syncNeedsAction: Auth.auth().currentUser != nil
                && !unsyncedRides.isEmpty
                && networkMonitor.isConnected,
            isOffline: !networkMonitor.isConnected,
            isVisible: presentationMode == .idleDashboard,
            onOpenRecent: openRecentActivity,
            onOpenHistory: onNavigateHistory,
            onOpenCommunity: onNavigateCommunity,
            onOpenGroupMap: openExplicitGroupMap,
            onOpenGamification: { showGamificationCollection = true },
            scrollToTopRequest: scrollToTopRequest,
            onOpenLiveSharing: {
                if liveRideOn {
                    showHomeSharing = true
                    return
                }
                switch HomeLiveSharingTapAction.resolve(
                    liveSharingActive: liveSharingManager.isActive,
                    groupActive: groupRide.state.isActive,
                    isAuthenticated: Auth.auth().currentUser != nil
                ) {
                case .showGroupActiveBlocked:
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Solo live sharing is unavailable during a group ride."),
                        style: .warning
                    )
                case .openSetupSheet:
                    showHomeSharing = true
                }
            },
            liveSharingActive: liveSharingManager.isActive,
            isStandbyActive: trackingManager.isStandbyActive,
            onStopStandby: {
                TelemetryManager.shared.trackHandsFreeDisabled(surface: "standby_banner")
                trackingManager.stopStandby()
            },
            showHandsFreeTip: HandsFreeReliabilityPolicy.shouldShowHomeHandsFreeTip(
                isStandbyActive: trackingManager.isStandbyActive,
                autoTripChainingEnabled: autoTripChainingEnabled,
                tipDismissed: autoTripChainingTipDismissed,
                hasUnreadBroadcast: broadcasts.unread(
                    release: OperatorBroadcastReceiver.currentRelease()
                ).first != nil
            ),
            onEnableHandsFree: {
                HandsFreePreferencesMigration.setHandsFreeEnabled(true)
                TelemetryManager.shared.trackHandsFreeEnabled(
                    surface: "home_top_slot",
                    dwellMinutes: autoEndDwellMinutes
                )
                let armed = trackingManager.armStandbyFromHome()
                if !armed {
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Hands-free enabled"),
                        style: .success
                    )
                }
            },
            onDismissHandsFreeTip: {
                autoTripChainingTipDismissed = true
            },
            watcherInboxInvite: trustedWatchers.inboxInvite,
            onWatchLiveInvite: watchLiveInvite,
            trustedWatcherCount: trustedWatchers.watchers.count,
            onManageWatchers: { showHomeSharing = true },
            onShareEarlyRoute: { rideId in
                if let found = ride(with: rideId) {
                    exportRide = found
                }
            },
            classicLayoutOn: classicLayoutOn,
            classicWeekGoal: classicWeekGoal,
            classicRecapReady: classicRecapPeriod != nil,
            // TASK-468: off keeps Ride together + Live sharing cards (§14).
            rxLiveRide: liveRideOn,
            liveRideCountsLine: liveRideOn ? LiveRideHomeCopy.homeCardCounts(LiveRideManager.shared.state) : nil,
            liveRideActive: liveRideOn ? LiveRideManager.shared.state.isActive : nil,
            // The pill (54), plus the "Try the 2027 home" bubble (32 + 6) while it shows, so the
            // bubble covers no card (Product 26 Dec 16:07).
            // The switch's bottom edge: 8 pt from the top plus its 44 pt height (38 pt segments,
            // 3 pt padding each side), so Classic's first card sits 12 pt under it (Product 27 Dec).
            topBarClearance: showsHomeToggle ? (showsTryHint ? 52 + 38 : 52) : 0,
            onSelectWeekGoal: selectWeekGoal,
            onOpenRecap: classicRecapPeriod.map { period in
                {
                    closeClassicRecap()
                    RecapOpenRequest.shared.open(period.toRecapPeriod, source: .history)
                }
            },
            onCloseRecap: closeClassicRecap
        )
    }

    // MARK: - TASK-468 Live ride

    /// Whether Live ride replaces Live sharing and Ride together here (`rx_live_ride` and the iOS screens).
    private var liveRideOn: Bool { LiveRideAvailability.isOn() }

    /// Opens the live viewer from a watcher's invitation, on the deck and on the World alike.
    private func watchLiveInvite(_ invite: WatcherInboxInvite) {
        TelemetryManager.shared.trackWatcherPushOpened()
        let resolvedId = URL(string: invite.shareUrl).flatMap(LiveShareLink.parseSessionURL)
            ?? invite.sessionId
        activeViewerSession = LiveViewerSessionItem(id: resolvedId)
    }

    /// The group pill opens Live ride's share sheet with Live ride on (Android's GroupPresenceHost),
    /// and the Community sheet otherwise.
    private func openGroupPillTarget() {
        if liveRideOn { showHomeSharing = true } else { showGroupSheet = true }
    }

    /// The activity a Live ride starts with: the picked one before a ride, the ride's own during one.
    private var liveRidePersona: RidePersona {
        trackingManager.state == .idle ? selectedDashboardPersona : trackingManager.selectedPersona
    }

    @ViewBuilder
    private var liveRideShareSheet: some View {
        let persona = liveRidePersona
        LiveRideShareSheet(
            liveRideState: LiveRideManager.shared.state,
            activity: LiveRideActivity(persona: persona),
            isAuthenticated: Auth.auth().currentUser != nil,
            isRecordingActive: trackingManager.state != .idle,
            trustedWatchers: trustedWatchers.watchers,
            onStartLiveRide: { durationMinutes, notifyWatchersOnEnd in
                startLiveRide(durationMinutes: durationMinutes, notifyWatchersOnEnd: notifyWatchersOnEnd, persona: persona)
            },
            onStartRideWithoutLive: trackingManager.state == .idle
                ? { trackingManager.startTracking(persona: persona) }
                : nil,
            onStopOrLeave: {
                Task { await LiveRideManager.shared.stopOrLeave(reason: .riderStopped) }
            },
            onShareLink: { shareLiveRideLink() },
            onCopyLink: { copyLiveRideLink() },
            onInviteWatcher: shareWatcherInviteLink,
            onToggleWatcherAutoNotify: { uid, enabled in
                Task {
                    if !(await trustedWatchers.setAutoNotify(watcherUid: uid, enabled: enabled)) {
                        ToastManager.shared.show(
                            message: LocalizationHelper.localized("Could not update watcher notification setting."),
                            style: .error
                        )
                    }
                }
            },
            onRemoveWatcher: { uid in
                Task {
                    if !(await trustedWatchers.removeWatcher(watcherUid: uid)) {
                        ToastManager.shared.show(
                            message: LocalizationHelper.localized("Could not remove trusted watcher."),
                            style: .error
                        )
                    }
                }
            },
            sharePayload: $liveRideSharePayload,
            allowsJoining: Binding(
                get: { LiveRideManager.shared.allowsJoining },
                set: { LiveRideManager.shared.allowsJoining = $0 }
            ),
            // Off cancels the notice at stop; the stop request sends this flag (Product, 26 Dec 08:09).
            notifyWatchersOnEnd: Binding(
                get: { liveSharingManager.notifyWatchersOnEnd },
                set: { liveSharingManager.notifyWatchersOnEnd = $0 }
            ),
            linkToShare: LiveRideManager.shared.linkToShare
        )
    }

    /// The system share sheet: from inside the open Live ride sheet, where a sheet on HomeView
    /// would be dropped; from HomeView otherwise (the old live share sheet, or after Go live has
    /// closed the Live ride sheet).
    private func presentShareItems(_ items: [Any]) {
        if liveRideOn && showHomeSharing {
            liveRideSharePayload = ShareSheetPayload(activityItems: items)
        } else {
            liveShareSharePayload = LiveShareSharePayload(activityItems: items)
        }
    }

    /// Android's `onStartLiveRide`: start the ride first when none is recording (a location prompt
    /// or the denied recovery means no ride yet, so nothing goes live), then go live with up to
    /// five auto-notify watchers. The link is copied, and shared when no watcher hears of it.
    private func startLiveRide(durationMinutes: Int, notifyWatchersOnEnd: Bool, persona: RidePersona) {
        guard Auth.auth().currentUser != nil else {
            ToastManager.shared.show(message: LocalizationHelper.localized("Sign in to share your live location."), style: .warning)
            return
        }
        let wasIdle = trackingManager.state == .idle
        if wasIdle {
            trackingManager.startTracking(persona: persona)
            guard trackingManager.state != .idle else { return }
        }
        let watchers = autoNotifyWatchersSelection()
        let request = LiveRideHostRequest(
            activity: LiveRideActivity(persona: persona),
            durationMinutes: durationMinutes,
            watcherUids: Array(watchers.uids.prefix(5)),
            sharedWatcherNames: Array(watchers.names.prefix(5)),
            notifyWatchersOnEnd: notifyWatchersOnEnd
        )
        Task { @MainActor in
            switch await LiveRideManager.shared.startAsHost(request, source: wasIdle ? .startSheet : .rideScreen) {
            case .success(let started):
                copyLiveRideLink(started, showToast: false)
                if watchers.uids.isEmpty { shareLiveRideLink(started) }
                if started.groupId == nil {
                    if liveRideSharePayload != nil || liveShareSharePayload != nil {
                        pendingWatchOnlyNotice = true
                    } else {
                        showWatchOnlyNotice()
                    }
                }
            case .failure(let error):
                ToastManager.shared.show(
                    message: LiveRideJoinCoordinator.message(for: error, fallbackId: "liveRideStartFailed"),
                    style: .error
                )
            }
        }
    }

    private func showWatchOnlyNotice() {
        pendingWatchOnlyNotice = false
        ToastManager.shared.show(message: LiveRideStrings.text("liveRideWatchOnlyNotice") ?? "", style: .info)
    }

    private func shareLiveRideLink(_ state: LiveRideState? = nil) {
        let current = state ?? LiveRideManager.shared.state
        // "Let friends join" decides, from the sheet and right after a start alike.
        guard let link = LiveRideManager.shared.linkToShare(for: current), !link.isEmpty else { return }
        let message = LiveRideSheetStrings.shareMessage(current.activity, link: link)
        TelemetryManager.shared.trackLiveRide(LiveRideTelemetry.linkShared(
            target: .systemSheet, counts: LiveRideCounts(riders: current.ridersCount, watchers: current.watchersCount)))
        presentShareItems([message])
    }

    private func copyLiveRideLink(_ state: LiveRideState? = nil, showToast: Bool = true) {
        let current = state ?? LiveRideManager.shared.state
        guard let link = LiveRideManager.shared.linkToShare(for: current), !link.isEmpty else { return }
        UIPasteboard.general.string = link
        TelemetryManager.shared.trackLiveRide(LiveRideTelemetry.linkShared(
            target: .copy, counts: LiveRideCounts(riders: current.ridersCount, watchers: current.watchersCount)))
        if showToast {
            ToastManager.shared.show(message: LiveRideSheetStrings.text("liveShareCopied"), style: .success)
        }
    }

    private func autoNotifyWatchersSelection() -> (uids: [String], names: [String]) {
        let enabled = trustedWatchers.watchers.filter(\.autoNotify)
        return (enabled.map(\.uid), enabled.map(\.displayName))
    }

    private func shareLiveShareLink() {
        guard let link = liveSharingManager.shareLink else { return }
        let message = LocalizationHelper.formatted("Track my live ride on TrackMe: %@", link)
        liveShareSharePayload = LiveShareSharePayload(activityItems: [message])
    }

    private func copyLiveShareLink() {
        guard let link = liveSharingManager.shareLink else { return }
        UIPasteboard.general.string = link
        ToastManager.shared.show(
            message: LocalizationHelper.localized("Link copied to clipboard"),
            style: .success
        )
    }

    private func shareWatcherInviteLink() {
        guard !isCreatingWatcherInvite else { return }
        guard Auth.auth().currentUser != nil else {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("Sign in to share your live location."),
                style: .warning
            )
            return
        }
        isCreatingWatcherInvite = true
        Task { @MainActor in
            defer { isCreatingWatcherInvite = false }
            switch await trustedWatchers.createWatcherInviteLink() {
            case .success(let link):
                UIPasteboard.general.string = link
                let message = LocalizationHelper.formatted("Add me as a trusted contact on TrackMe to see my live rides: %@", link)
                presentShareItems([message])
            case .failure(let error):
                ToastManager.shared.show(
                    message: error.localizedDescription,
                    style: .error
                )
            }
        }
    }

    private func launchDirectLiveShare(
        durationMinutes: Int,
        notifyWatchersOnEnd: Bool = true
    ) {
        guard Auth.auth().currentUser != nil else {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("Sign in to share your live location."),
                style: .warning
            )
            return
        }
        guard !groupRide.state.isActive else {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("Solo live sharing is unavailable during a group ride."),
                style: .warning
            )
            return
        }
        showFullRideHudForPrimaryShare = false
        pendingAutoShareOnLinkReady = autoNotifyWatchersSelection().uids.isEmpty
        if trackingManager.state == .idle {
            pendingDirectShareDuration = durationMinutes
            pendingDirectShareNotifyOnEnd = notifyWatchersOnEnd
            trackingManager.startTracking(persona: selectedDashboardPersona)
            if trackingManager.state != .idle {
                pendingDirectShareDuration = nil
                startDirectLiveShareSession(durationMinutes: durationMinutes, notifyWatchersOnEnd: notifyWatchersOnEnd)
            }
        } else {
            startDirectLiveShareSession(durationMinutes: durationMinutes, notifyWatchersOnEnd: notifyWatchersOnEnd)
        }
    }

    private func startDirectLiveShareSession(
        durationMinutes: Int,
        notifyWatchersOnEnd: Bool = true
    ) {
        let selection = autoNotifyWatchersSelection()
        pendingAutoShareOnLinkReady = selection.uids.isEmpty
        liveSharingManager.startSession(
            durationMinutes: durationMinutes,
            stopOnRideEnd: true,
            watcherUids: selection.uids,
            isLiveSharePrimary: true,
            sharedWatcherNames: selection.names,
            notifyWatchersOnEnd: notifyWatchersOnEnd
        )
    }

    @MapContentBuilder
    private var homeMapContent: some MapContent {
        if presentationMode == .activeTrackingMap {
            UserAnnotation()
        }
        if presentationMode == .activeTrackingMap, scenePhase != .background, !displayTrackCoordinates.isEmpty {
            MapPolyline(coordinates: displayTrackCoordinates)
                .stroke(
                    LinearGradient(
                        colors: [BrandColor.cyanBright, BrandColor.cyanDeep],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)
                )
        }
        if isMapInteractive {
            ForEach(visibleHeadingTailSegments) { segment in
                MapPolyline(coordinates: [segment.start, segment.end])
                    .stroke(
                        GroupMemberTint.color(index: groupRosterIndex(for: segment.uid))
                            .opacity(segment.opacity),
                        style: StrokeStyle(
                            lineWidth: segment.lineWidth,
                            lineCap: .round,
                            lineJoin: .round
                        )
                    )
            }
            ForEach(visibleGroupPositions) { member in
                groupMemberAnnotation(member)
            }
            if let lat = groupRide.state.destinationLat, let lng = groupRide.state.destinationLng {
                Marker(
                    LocalizationHelper.localized("Destination"),
                    systemImage: "flag.checkered",
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng)
                )
            }
        }
    }

    private func groupMemberAnnotation(_ member: GroupWire.MemberPosition) -> some MapContent {
        let rosterMember = groupRide.state.roster.first(where: { $0.uid == member.uid })
        let label = rosterMember?.displayName ?? LocalizationHelper.localized("Rider")
        let initials = rosterMember?.initials ?? "?"
        let tint = GroupMemberTint.color(index: groupRosterIndex(for: member.uid))
        let stale = isGroupPositionStale(member)
        let age = groupPositionAgeText(member)
        let status = groupStatus(for: member.uid)?.status

        return Annotation(
            label,
            coordinate: CLLocationCoordinate2D(latitude: member.lat, longitude: member.lng)
        ) {
            Button {
                selectedGroupMember = member
            } label: {
                GroupMemberBadge(
                    initials: initials,
                    tint: tint,
                    isStale: stale,
                    ageText: age,
                    status: status
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(groupMarkerAccessibilityLabel(member))
        }
    }

    private func groupRosterIndex(for uid: String) -> Int {
        groupRide.state.roster.firstIndex(where: { $0.uid == uid }) ?? 0
    }

    private func selectDashboardPersona(_ persona: RidePersona) {
        selectedDashboardPersona = persona
        dashboardSelectionCameFromPicker = true
        Haptics.selection()
    }

    private func openRecentActivity(_ recent: HomeRecentActivity) {
        TelemetryManager.shared.trackHomeRecentActivityOpened(persona: recent.persona)
        selectedRecentRideId = recent.localId
    }

    private func openExplicitGroupMap() {
        explicitGroupMap = true
        focusGroupMapOverview()
        TelemetryManager.shared.trackHomeGroupMapOpened()
    }

    private func ride(with id: UUID) -> Ride? {
        var descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func trackDashboardEntryIfNeeded() {
        guard scenePhase == .active,
              presentationMode == .idleDashboard,
              let summary = dashboard.summary else { return }
        if !didTrackDashboardEntry {
            didTrackDashboardEntry = true
            TelemetryManager.shared.trackHomeDashboardViewed(historyBucket: summary.historyBucket)
        }
        if let insight = summary.insight, trackedInsightValue != insight.analyticsValue {
            trackedInsightValue = insight.analyticsValue
            TelemetryManager.shared.trackHomeInsightShown(insight)
        }
    }

    private func refreshActiveMapGeometry(forceReturnFrame: Bool) {
        let isVisible = scenePhase != .background && presentationMode == .activeTrackingMap
        guard isVisible else {
            _ = mapGeometryGate.update(
                source: [],
                isMapVisible: false,
                thermalLevel: ThermalLevel.fromProcessInfo(),
                nowSeconds: ProcessInfo.processInfo.systemUptime
            )
            return
        }
        let coords = trackingManager.points.map(\.coordinate)
        displayTrackCoordinates = mapGeometryGate.update(
            source: coords,
            isMapVisible: true,
            thermalLevel: ThermalLevel.fromProcessInfo(),
            nowSeconds: ProcessInfo.processInfo.systemUptime,
            forceReturnFrame: forceReturnFrame
        )
    }

    private func formatDuration(_ timeInterval: TimeInterval) -> String {
        let totalSeconds = Int(timeInterval)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }

    private var activeMetricLine: RideHudMetrics.Line {
        RideHudMetrics.line(
            persona: trackingManager.selectedPersona,
            currentSpeedMps: trackingManager.currentSpeed,
            distanceMeters: trackingManager.totalDistance,
            durationSeconds: trackingManager.durationInMillis / 1000.0,
            unit: unitSettings.unit
        )
    }

    private var movementMetric: RideMovementMetric {
        let line = activeMetricLine
        let label = line.kind == .pace
            ? LocalizationHelper.localized("Pace")
            : LocalizationHelper.localized("Speed")
        let a11y = (line.kind == .pace && line.current == "--")
            ? LocalizationHelper.localized("No current pace")
            : line.currentAccessibility
        return RideMovementMetric(
            label: label,
            value: line.current,
            unit: line.unit,
            accessibilityValue: a11y
        )
    }

    private var groupTimeLeftText: String {
        let remaining = max(
            0,
            Date(timeIntervalSince1970: TimeInterval(groupRide.state.expiresAtMillis) / 1000)
                .timeIntervalSinceNow
        )
        return formatDuration(remaining)
    }

    private var groupTimeLeftAccessibilityValue: String {
        guard groupRide.state.hasStarted else {
            return LocalizationHelper.localized("Not started")
        }
        return LocalizationHelper.formatted("%@ remaining", groupTimeLeftText)
    }

    private var defaultFollowSpan: MKCoordinateSpan {
        MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
    }

    private func clearCameraFollow() {
        cameraFollowMode = false
    }

    // MARK: TASK-474 group ride camera (A you / B the group within 3 km)

    /// A group live ride on the ride screen. Solo rides and the flag off keep today's camera.
    private var groupCameraOn: Bool {
        liveRideOn && groupRide.state.isActive && trackingManager.state != .idle
    }

    private var groupCameraRiders: [CLLocationCoordinate2D] {
        let selfUID = Auth.auth().currentUser?.uid
        return groupRide.state.positions
            .filter { $0.uid != selfUID }
            .map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
    }

    private var groupCameraHasGroup: Bool {
        groupCameraOn && LiveRideGroupCamera.hasGroupView(you: trackingManager.points.last?.coordinate,
                                                          riders: groupCameraRiders)
    }

    private var groupCameraKey: GroupCameraKey {
        GroupCameraKey(running: groupCameraOn && cameraFollowMode && presentationMode == .activeTrackingMap
                           && scenePhase == .active,
                       taps: groupCameraTaps)
    }

    /// The ride GPS button: in a group with riders in range it jumps to the other view and
    /// switching carries on from there (a drag paused it); otherwise today's recenter.
    private func tapRideLocate() {
        guard groupCameraHasGroup else {
            groupCameraView = .you
            rearmCameraFollow()
            return
        }
        cameraFollowMode = true
        groupCameraTaps &+= 1
        switchGroupCamera(to: groupCameraView.other)
    }

    private func switchGroupCamera(to view: LiveRideGroupView) {
        guard view != groupCameraView else { return }
        groupCameraView = view
        if reduceMotion {
            updateFollowCamera()
        } else {
            withAnimation(.easeInOut(duration: 0.6)) { updateFollowCamera() }
        }
    }

    private func rearmCameraFollow() {
        cameraFollowMode = true
        hasFollowCameraPosition = false
        guard let coordinate = trackingManager.points.last?.coordinate else {
            position = .userLocation(followsHeading: false, fallback: .automatic)
            return
        }

        // Recenter is the one control allowed to re-arm follow. As on Android,
        // it may choose the deliberate recenter zoom; subsequent follow fixes
        // preserve that span (§0.3 / §1).
        let region = MKCoordinateRegion(center: coordinate, span: defaultFollowSpan)
        mapRegion = region
        position = .region(region)
        hasFollowCameraPosition = true
    }

    private func updateFollowCamera() {
        let budget = MapPresentationPolicy.budget(
            isMapVisible: scenePhase != .background && presentationMode == .activeTrackingMap,
            thermalLevel: ThermalLevel.fromProcessInfo()
        )
        guard budget.shouldBuildGeometry,
              cameraFollowMode,
              trackingManager.state != .idle,
              let coordinate = trackingManager.points.last?.coordinate else { return }

        let region: MKCoordinateRegion
        if groupCameraOn {
            // TASK-474: B fits you and the riders within 3 km; A is today's ride zoom on you.
            region = (groupCameraView == .group
                ? LiveRideGroupCamera.groupRegion(you: coordinate, riders: groupCameraRiders) : nil)
                ?? MKCoordinateRegion(center: coordinate, span: defaultFollowSpan)
        } else {
            let span = hasFollowCameraPosition ? (mapRegion?.span ?? defaultFollowSpan) : defaultFollowSpan
            region = MKCoordinateRegion(center: coordinate, span: span)
        }
        if budget.allowHeavyAnimations {
            position = .region(region)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                position = .region(region)
            }
        }
        mapRegion = region
        hasFollowCameraPosition = true
    }

    private func focusPendingGroupMember() {
        guard let uid = groupRide.consumeMapFocusUID() else { return }
        guard let member = groupRide.state.positions.first(where: { $0.uid == uid }) else {
            ToastManager.shared.show(
                message: LocalizationHelper.localized("This rider has no current location to show."),
                style: .info
            )
            return
        }

        clearCameraFollow()
        let coordinate = CLLocationCoordinate2D(latitude: member.lat, longitude: member.lng)
        let region = MKCoordinateRegion(center: coordinate, span: mapRegion?.span ?? defaultFollowSpan)
        mapRegion = region
        position = .region(region)
    }

    @ViewBuilder
    private var groupMapFloatingButton: some View {
        // TASK-468: Android hides its GroupMapButton with Live ride on; the Live chip leads instead.
        if groupRide.state.isActive && !liveRideOn {
            Button(action: { showGroupSheet = true }) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "person.2.fill")
                        .font(.title3)
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(BrandColor.primaryFill.gradient)
                        .clipShape(Circle())
                        .shadow(color: BrandColor.primaryFill.opacity(0.5), radius: 6)
                    Text("\(groupRide.state.memberCount)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(BrandColor.success, in: Circle())
                }
            }
            .accessibilityLabel(LocalizationHelper.localized("Group sharing active"))
            .accessibilityValue(groupTimeLeftAccessibilityValue)
        }
    }

    private var shouldShowStationaryHint: Bool {
        (trackingManager.state == .tracking || trackingManager.state == .gpsLost)
            && trackingManager.totalDistance < 5.0
            && trackingManager.elapsedDurationInMillis >= 12_000
    }

    private var isPowerSaveActive: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let rawBattery = UIDevice.current.batteryLevel
        let battery = rawBattery >= 0 ? Int(rawBattery * 100) : 100
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        return LiveSharingManager.isEffectivePowerSave(isOsLowPower: isLowPower, batteryLevel: battery)
    }

    private var activeMapStatusModel: ActiveRideMapStatusModel {
        let showBackToBroadcast = liveSharingManager.isLiveSharePrimary
            && (liveSharingManager.isActive || liveSharingManager.isStarting)
            && showFullRideHudForPrimaryShare
        let liveRide = LiveRideManager.shared.state
        let liveRideLive = liveRideOn && liveRide.isActive
        return ActiveRideMapStatusModel.resolve(
            trackingState: trackingManager.state,
            gpsAccuracyMeters: trackingManager.gpsAccuracyMeters,
            isGpsLostWarningActive: trackingManager.isGpsLostWarningActive,
            timeSinceLastGps: trackingManager.timeSinceLastGps,
            unit: unitSettings.unit,
            isAutoPaused: trackingManager.isAutoPaused,
            autoPauseEnabled: AutoPausePreference.isEnabled(),
            autoTripChainingEnabled: autoTripChainingEnabled,
            isCurrentRideAutoStarted: trackingManager.isCurrentRideAutoStarted,
            isOffline: !networkMonitor.isConnected && !groupRide.state.isActive,
            groupPresenceShown: groupRide.state.isActive,
            isLiveSharing: liveSharingManager.isActive,
            activeLiveViewers: liveSharingManager.activeViewers,
            isPowerSaveActive: isPowerSaveActive,
            // TASK-468: the Live chip while a Live ride is live; it opens the share sheet. The counts
            // show as icons with numbers (#68, Ride.jpg) and the chip text is their spoken label.
            liveRideChipText: liveRideOn ? LiveRideHomeCopy.chipText(liveRide, liveRideEnabled: true) : nil,
            showBackToBroadcastPill: showBackToBroadcast,
            liveRidePersona: liveRideLive ? liveRide.activity.persona : nil,
            liveRideRiders: liveRideLive ? liveRide.ridersCount : nil,
            liveRideWatchers: liveRideLive ? liveRide.watchersCount : nil
        )
    }

    private func handleTapLiveChip() {
        if liveRideOn && LiveRideManager.shared.state.isActive {
            showHomeSharing = true
            return
        }
        if liveSharingManager.isLiveSharePrimary && showFullRideHudForPrimaryShare {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                showFullRideHudForPrimaryShare = false
            }
        } else {
            shareLiveShareLink()
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }

    private func handleStopRide() {
        if RideStartAbortPolicy.isShortIndoorTest(
            durationInMillis: trackingManager.elapsedDurationInMillis,
            distanceMeters: trackingManager.totalDistance
        ) {
            showDiscardRideDialog = true
        } else {
            if liveSharingManager.isLiveSharePrimary {
                TelemetryManager.shared.trackDirectLiveShareStoppedRide()
            }
            trackingManager.stopTracking()
        }
    }

    @ViewBuilder
    private var idleControlsView: some View {
        if classicLayoutOn && !showsWorld {
            VStack(spacing: 8) {
                if let minutes = minutesUntilSunset {
                    Text(LocalizationHelper.formatted("Sunset in %@ min", String(minutes)))
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                }
                if let proximity = startProximity {
                    Text(LocalizationHelper.formatted(
                        "This one takes you past %@.", proximity.levelName
                    ))
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)
                }
                ClassicStartDock(
                    selectedPersona: selectedDashboardPersona,
                    onOpenStartSheet: { showDashboardPersonaPicker = true },
                    onStartImmediately: startFromDock
                )
            }
        } else {
        ZStack(alignment: .bottom) {
            RadialStartTrackingControl(
                launchState: $rideStartLaunch,
                preselectedPersona: selectedDashboardPersona,
                showEmbeddedPersonaButton: false,
                onOpenAllPersonas: { showDashboardPersonaPicker = true },
                onAbort: { method in
                    TelemetryManager.shared.trackRideStartAborted(method: method)
                },
                onInteractionActiveChange: { active in
                    isRadialInteractionActive = active
                    if active {
                        isModeStripExpanded = false
                        didInteractWithModeStripThisSession = true
                    }
                }
            ) { persona in
                legacyStartHintSeen = true
                let method = dashboardSelectionCameFromPicker || persona != selectedDashboardPersona
                    ? "persona_picker"
                    : "primary"
                selectedDashboardPersona = persona
                TelemetryManager.shared.trackActivityStartCTATapped(
                    persona: persona,
                    method: method
                )
                dashboardSelectionCameFromPicker = false
                trackingManager.startTracking(persona: persona)
            }

            if !isRadialInteractionActive {
                VStack(spacing: 8) {
                    if let minutes = minutesUntilSunset {
                        Text(LocalizationHelper.formatted("Sunset in %@ min", String(minutes)))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                    }
                    if let proximity = startProximity {
                        Text(LocalizationHelper.formatted(
                            "This one takes you past %@.", proximity.levelName
                        ))
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    }
                    QuickActivityModeStrip(
                        selectedPersona: selectedDashboardPersona,
                        isExpanded: isModeStripExpanded,
                        onToggleExpanded: {
                            didInteractWithModeStripThisSession = true
                            if reduceMotion {
                                isModeStripExpanded.toggle()
                            } else {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    isModeStripExpanded.toggle()
                                }
                            }
                        },
                        onSelectPersona: { persona in
                            if let next = QuickActivityModePolicy.resolveTap(current: selectedDashboardPersona, tapped: persona) {
                                let previous = selectedDashboardPersona
                                selectDashboardPersona(next)
                                TelemetryManager.shared.trackActivityModeChipSelected(persona: next, previousPersona: previous)
                            }
                            didInteractWithModeStripThisSession = true
                            if reduceMotion {
                                isModeStripExpanded = false
                            } else {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    isModeStripExpanded = false
                                }
                            }
                        }
                    )
                    if liveRideOn {
                        // TASK-468: Android's "Share live" chip under the mode strip opens the share sheet.
                        Button { showHomeSharing = true } label: {
                            Label(LiveRideStrings.text("liveRideShareLiveSwitch") ?? "", systemImage: "dot.radiowaves.left.and.right")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(.regularMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, -2)
                    }
                }
                .padding(.bottom, 108)
                .transition(.opacity)
            }
        }
        }
    }

    @ViewBuilder
    private var activeHUDView: some View {
        if RideStartAbortPolicy.canOfferPostCommitUndo(
            durationInMillis: trackingManager.elapsedDurationInMillis,
            distanceMeters: trackingManager.totalDistance
        ) {
            Button(role: .destructive) {
                let wasAutoStarted = trackingManager.isCurrentRideAutoStarted
                let elapsedSeconds = Int(trackingManager.elapsedDurationInMillis / 1000)
                let distanceMeters = Int(trackingManager.totalDistance)
                guard trackingManager.discardNearEmptyRideStart() else { return }
                Haptics.notify(.warning)
                TelemetryManager.shared.trackRideStartAborted(method: .postCommitUndo)
                if wasAutoStarted {
                    TelemetryManager.shared.trackHandsFreeFalseStartAborted(
                        elapsedSeconds: elapsedSeconds,
                        distanceMeters: distanceMeters
                    )
                }
            } label: {
                Label(LocalizationHelper.localized("Cancel"), systemImage: "xmark")
                    .font(.subheadline.bold())
            }
            .buttonStyle(.bordered)
            .tint(BrandColor.destructive)
        }

        let showBroadcastHud = liveSharingManager.isLiveSharePrimary
            && (liveSharingManager.isActive || liveSharingManager.isStarting)
            && !showFullRideHudForPrimaryShare

        if showBroadcastHud {
            LiveShareBroadcastHudView(
                trackingState: trackingManager.state,
                distanceText: UnitFormatter.distance(meters: trackingManager.totalDistance, unit: unitSettings.unit),
                elapsedDurationText: formatDuration(trackingManager.elapsedDurationInMillis / 1000),
                timeSinceLastGps: trackingManager.timeSinceLastGps,
                isGpsLostWarningActive: trackingManager.isGpsLostWarningActive,
                isOffline: !networkMonitor.isConnected && !groupRide.state.isActive,
                liveSharingManager: liveSharingManager,
                onExpandRideTelemetry: {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        showFullRideHudForPrimaryShare = true
                    }
                },
                onCopyShare: copyLiveShareLink,
                onSendShare: shareLiveShareLink,
                onStopShareAndRide: handleStopRide,
                onKeepRecordingRide: {
                    TelemetryManager.shared.trackDirectLiveShareKeptRide()
                    showFullRideHudForPrimaryShare = false
                    liveSharingManager.stopSession()
                    liveSharingManager.demotePrimaryToRideOnly()
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Live sharing stopped"),
                        style: .info
                    )
                }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            let line = activeMetricLine
            let metric = movementMetric
            ActiveRideHUD(
                trackingState: trackingManager.state,
                persona: trackingManager.selectedPersona,
                isAutoPaused: trackingManager.isAutoPaused,
                isLiveSharing: liveSharingManager.isActive,
                isLiveShareStarting: liveSharingManager.isStarting,
                isLiveShareAuthenticated: Auth.auth().currentUser != nil,
                isOffline: !networkMonitor.isConnected && !groupRide.state.isActive,
                duration: formatDuration(trackingManager.durationInMillis / 1000),
                elapsedDuration: formatDuration(trackingManager.elapsedDurationInMillis / 1000),
                speedLabel: metric.label,
                speedValue: line.current,
                speedUnit: line.unit,
                speedAccessibilityValue: metric.accessibilityValue,
                avgSpeedValue: line.average,
                avgSpeedAccessibilityValue: line.averageAccessibility,
                rideStartTime: trackingManager.rideStartTime,
                distanceValue: UnitFormatter.distanceValue(meters: trackingManager.totalDistance, unit: unitSettings.unit),
                distanceUnit: UnitFormatter.distanceUnitLabel(unitSettings.unit),
                distanceAccessibilityValue: UnitFormatter.distance(meters: trackingManager.totalDistance, unit: unitSettings.unit),
                showsStationaryHint: shouldShowStationaryHint,
                activeLiveViewers: liveSharingManager.activeViewers,
                // TASK-468: with Live ride on, Share opens its sheet instead of the live share drawer.
                liveRideActive: liveRideOn && LiveRideManager.shared.state.isActive,
                stopResetToken: stopControlResetToken,
                onOpenLiveRideSheet: liveRideOn ? { showHomeSharing = true } : nil,
                onPauseToggle: {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
                        if trackingManager.state == .paused || trackingManager.state == .storageLow {
                            trackingManager.resumeTracking()
                        } else {
                            trackingManager.pauseTracking()
                        }
                    }
                },
                onStop: handleStopRide,
                onStartShare: {
                    guard Auth.auth().currentUser != nil else {
                        ToastManager.shared.show(
                            message: LocalizationHelper.localized("Sign in to share your live location."),
                            style: .warning
                        )
                        return
                    }
                    guard !groupRide.state.isActive else {
                        ToastManager.shared.show(
                            message: LocalizationHelper.localized("Solo live sharing is unavailable during a group ride."),
                            style: .warning
                        )
                        return
                    }
                    let selection = autoNotifyWatchersSelection()
                    pendingAutoShareOnLinkReady = selection.uids.isEmpty
                    liveSharingManager.startSession(
                        durationMinutes: LiveShareDurations.plainShareUntilRideStopsMinutes,
                        stopOnRideEnd: true,
                        watcherUids: selection.uids,
                        sharedWatcherNames: selection.names
                    )
                },
                onStopShare: {
                    liveSharingManager.stopSession()
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Live sharing stopped"),
                        style: .info
                    )
                },
                onShareLink: shareLiveShareLink,
                onCopyLink: copyLiveShareLink,
                onShareAuthRequired: {
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Sign in to share your live location."),
                        style: .warning
                    )
                }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func focusGroupMapOverview() {
        var coordinates = groupRide.state.positions.map {
            CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng)
        }
        if let latitude = groupRide.state.destinationLat,
           let longitude = groupRide.state.destinationLng {
            coordinates.append(CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
        }
        guard let first = coordinates.first else {
            mapRegion = HomeMapCamera.neutralRegion
            position = .region(HomeMapCamera.neutralRegion)
            return
        }

        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        let minimumLatitude = latitudes.min() ?? first.latitude
        let maximumLatitude = latitudes.max() ?? first.latitude
        let minimumLongitude = longitudes.min() ?? first.longitude
        let maximumLongitude = longitudes.max() ?? first.longitude
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (minimumLatitude + maximumLatitude) / 2,
                longitude: (minimumLongitude + maximumLongitude) / 2
            ),
            span: MKCoordinateSpan(
                latitudeDelta: max(0.02, (maximumLatitude - minimumLatitude) * 1.35),
                longitudeDelta: max(0.02, (maximumLongitude - minimumLongitude) * 1.35)
            )
        )
        clearCameraFollow()
        mapRegion = region
        position = .region(region)
    }

    private var visibleHeadingTailSegments: [GroupHeadingTailSegment] {
        let selfUID = Auth.auth().currentUser?.uid
        return groupRide.headingTailSegments(
            nowElapsedMillis: groupClockTick,
            selfUID: selfUID
        )
    }

    private var visibleGroupPositions: [GroupWire.MemberPosition] {
        guard let mapRegion else { return groupRide.state.positions }
        let latitudePadding = mapRegion.span.latitudeDelta * 0.15
        let longitudePadding = mapRegion.span.longitudeDelta * 0.15
        let minLatitude = mapRegion.center.latitude - mapRegion.span.latitudeDelta / 2 - latitudePadding
        let maxLatitude = mapRegion.center.latitude + mapRegion.span.latitudeDelta / 2 + latitudePadding
        let minLongitude = mapRegion.center.longitude - mapRegion.span.longitudeDelta / 2 - longitudePadding
        let maxLongitude = mapRegion.center.longitude + mapRegion.span.longitudeDelta / 2 + longitudePadding
        return groupRide.state.positions.filter {
            $0.lat >= minLatitude && $0.lat <= maxLatitude &&
            $0.lng >= minLongitude && $0.lng <= maxLongitude
        }
    }

    private func isGroupPositionStale(_ position: GroupWire.MemberPosition) -> Bool {
        !isGroupPositionFresh(position)
    }

    private func groupPositionAgeText(_ position: GroupWire.MemberPosition) -> String? {
        guard isGroupPositionStale(position) else { return nil }
        return GroupAgePresentation.text(positionAgeBucket(position), includesAgo: false)
    }

    private func isGroupPositionFresh(_ position: GroupWire.MemberPosition) -> Bool {
        guard let anchor = position.ageAnchor, anchor.isKnown else { return false }
        let age = StatusAge.currentAgeMillis(anchor: anchor, nowElapsedMillis: groupClockTick)
        return age < Int64(max(20, groupRide.state.syncIntervalSec * 2)) * 1_000
    }

    private func positionAgeBucket(_ position: GroupWire.MemberPosition) -> StatusAge.Bucket {
        guard let anchor = position.ageAnchor else { return .unknown }
        return StatusAge.bucket(
            anchor: anchor,
            nowElapsedMillis: groupClockTick,
            syncIntervalSec: groupRide.state.syncIntervalSec
        )
    }

    private func groupStatus(for uid: String) -> GroupWire.MemberStatus? {
        groupRide.state.statuses.first { $0.uid == uid }
    }

    private func groupMarkerAccessibilityLabel(_ member: GroupWire.MemberPosition) -> String {
        let name = groupRide.state.roster.first(where: { $0.uid == member.uid })?.displayName
            ?? LocalizationHelper.localized("Rider")
        var parts = [name]
        if let status = groupStatus(for: member.uid)?.status {
            parts.append(RiderStatusPresentation.label(for: status))
        }
        if let age = GroupAgePresentation.text(positionAgeBucket(member)) {
            parts.append(LocalizationHelper.formatted("Updated %@", age))
        }
        return parts.joined(separator: ", ")
    }

    private func groupEndNoticeText(_ notice: GroupEndNotice) -> String {
        switch notice.reason {
        case .removed:
            return LocalizationHelper.localized("You're no longer in this group.")
        case .expired, .ended:
            return notice.rideStillRecording
                ? LocalizationHelper.localized("This group has ended. Your ride is still recording.")
                : LocalizationHelper.localized("This group has ended.")
        }
    }
}

private enum HomeMapCamera {
    static let neutralRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
        span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 120)
    )
}

private struct HomeMapScrim: View {
    let mode: HomePresentationMode
    let reduceMotion: Bool

    var body: some View {
        LinearGradient(
            colors: mode == .idleDashboard
                // HomeIdleMapScrim already fades the map to ~10%, so this only has to give the
                // deck a little depth.
                ? [.black.opacity(0.18), .black.opacity(0.06)]
                : [.black.opacity(0.28), .black.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(
            reduceMotion ? nil : .linear(duration: 0.42),
            value: mode
        )
    }
}

/// TASK-446: the app background at 90% over the full-strength idle map, clear over the strip at the
/// bottom of the safe area, where MapKit draws Apple's Maps logo and Legal link (HomeIdleBackdrop).
/// MapKit draws the map itself into the safe areas too (under the status bar and the tab bar), so
/// those get the plain scrim and only the strip is clear.
private struct HomeIdleMapScrim: View {
    let isIdle: Bool
    let reduceMotion: Bool

    var body: some View {
        GeometryReader { geometry in
            let scrim = Color(.systemBackground).opacity(HomeIdleBackdrop.scrimOpacity)
            VStack(spacing: 0) {
                scrim.frame(height: geometry.safeAreaInsets.top)
                LinearGradient(
                    stops: HomeIdleBackdrop.stops(height: geometry.size.height).map {
                        Gradient.Stop(color: Color(.systemBackground).opacity($0.opacity), location: $0.location)
                    },
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: geometry.size.height)
                scrim.frame(height: geometry.safeAreaInsets.bottom)
            }
            .ignoresSafeArea()
        }
        .opacity(isIdle ? 1 : 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .linear(duration: 0.42), value: isIdle)
    }
}

private struct InteractiveHomeMapGestures: ViewModifier {
    let isEnabled: Bool
    let onGesture: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 1).onChanged { _ in onGesture() }
                )
                .simultaneousGesture(
                    MagnificationGesture().onChanged { _ in onGesture() }
                )
                .simultaneousGesture(
                    RotationGesture().onChanged { _ in onGesture() }
                )
        } else {
            content
        }
    }
}

private struct RideMovementMetric {
    let label: String
    let value: String
    let unit: String
    let accessibilityValue: String
}

private struct TrackMeMapControlModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .font(.title2)
            .foregroundStyle(colorScheme == .dark ? Color.white : Color(hex: 0x0F172A))
            .tint(colorScheme == .dark ? Color.white : Color(hex: 0x0F172A))
            .frame(width: 48, height: 48)
            .background(
                colorScheme == .dark ? Color(hex: 0x141C24).opacity(0.92) : Color.white.opacity(0.94),
                in: Circle()
            )
            .overlay(
                Circle().stroke(
                    colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                    lineWidth: 1
                )
            )
            .contentShape(Circle())
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.16), radius: 4, y: 2)
    }
}

/// Clears `item` when `isPresented` turns false. A typed modifier, not an inline `onChange`, so
/// HomeView's long modifier chain stays within the type checker's limit.
/// TASK-468 E1: runs `action` once the share sheet closes while something waits for it.
private struct AfterShareSheetCloses: ViewModifier {
    let isClosed: Bool
    let pending: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: isClosed) { _, closed in
            if closed && pending { action() }
        }
    }
}

private struct ClearsOnDismiss<Item>: ViewModifier {
    let isPresented: Bool
    @Binding var item: Item?

    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, isOpen in
            if !isOpen { item = nil }
        }
    }
}

private extension View {
    func trackMeMapControlStyle() -> some View {
        modifier(TrackMeMapControlModifier())
    }
}

private struct LiveShareSharePayload: Identifiable {
    let id = UUID()
    let activityItems: [Any]
}

/// Compact three-column metrics matching the active Android HUD. The visual
/// card is capped at accessibility3 while every value remains a VoiceOver item.
internal struct RideStatsCard: View {
    let isTracking: Bool
    let duration: String
    let speedValue: String
    let speedUnit: String
    let speedAccessibilityValue: String
    let distanceValue: String
    let distanceUnit: String
    let distanceAccessibilityValue: String

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        RideStatsRow(
            isTracking: isTracking,
            duration: duration,
            elapsedDuration: nil,
            speedLabel: LocalizationHelper.localized("Speed"),
            speedValue: speedValue,
            speedUnit: speedUnit,
            speedAccessibilityValue: speedAccessibilityValue,
            distanceValue: distanceValue,
            distanceUnit: distanceUnit,
            distanceAccessibilityValue: distanceAccessibilityValue
        )
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(0.14), radius: 12, x: 0, y: 6)
        .environment(\.dynamicTypeSize, dynamicTypeSize > .accessibility3 ? .accessibility3 : dynamicTypeSize)
    }
}

private struct RideStatsRow: View {
    let isTracking: Bool
    let duration: String
    let elapsedDuration: String?
    let speedLabel: String
    let speedValue: String
    let speedUnit: String
    let speedAccessibilityValue: String
    let distanceValue: String
    let distanceUnit: String
    let distanceAccessibilityValue: String

    @ScaledMetric(relativeTo: .title3) private var dividerHeight: CGFloat = 38

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                RideStatReadout(
                    label: LocalizationHelper.localized("Distance"),
                    value: distanceValue,
                    unit: distanceUnit,
                    accessibilityValue: distanceAccessibilityValue
                )

                Divider().frame(height: dividerHeight)

                if isTracking {
                    DurationStatReadout(
                        duration: duration,
                        elapsedDuration: elapsedDuration
                    )
                    Divider().frame(height: dividerHeight)
                }

                RideStatReadout(
                    label: speedLabel,
                    value: speedValue,
                    unit: speedUnit,
                    accessibilityValue: speedAccessibilityValue
                )
            }

            VStack(spacing: 10) {
                RideStatReadout(
                    label: LocalizationHelper.localized("Distance"),
                    value: distanceValue,
                    unit: distanceUnit,
                    accessibilityValue: distanceAccessibilityValue
                )
                if isTracking {
                    Divider()
                    DurationStatReadout(
                        duration: duration,
                        elapsedDuration: elapsedDuration
                    )
                }
                Divider()
                RideStatReadout(
                    label: speedLabel,
                    value: speedValue,
                    unit: speedUnit,
                    accessibilityValue: speedAccessibilityValue
                )
            }
        }
    }
}

private struct DurationStatReadout: View {
    let duration: String
    let elapsedDuration: String?

    var body: some View {
        VStack(spacing: 2) {
            RideStatReadout(
                label: LocalizationHelper.localized("Duration"),
                value: duration,
                unit: "",
                accessibilityValue: duration
            )
            if let elapsedDuration {
                Text(LocalizationHelper.formatted("Total %@", elapsedDuration))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LocalizationHelper.localized("Duration"))
        .accessibilityValue(elapsedDuration.map { "\(duration), total \($0)" } ?? duration)
    }
}

internal struct RideStatReadout: View {
    let label: String
    let value: String
    let unit: String
    let accessibilityValue: String

    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 11
    @ScaledMetric(relativeTo: .title3) private var valueSize: CGFloat = 23

    internal var accessibilityDescriptor: RideStatAccessibilityDescriptor {
        RideStatAccessibilityDescriptor(label: label, value: accessibilityValue)
    }

    var body: some View {
        VStack(alignment: .center, spacing: 4) {
            Text(label)
                .font(.system(size: labelSize, weight: .semibold, design: .rounded))
                .foregroundColor(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: valueSize, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescriptor.label)
        .accessibilityValue(accessibilityDescriptor.value)
    }
}

/// The semantic contract used by VoiceOver for a single ride metric.
internal struct RideStatAccessibilityDescriptor: Equatable {
    let label: String
    let value: String
}

/// Reusable Live ride Share / Active pill matching `#artboard-Ride` (56 pt height).
/// Off: solid green capsule with icon + "Share". On: dark navy-blue capsule with concentric `#29B6F6` ripple rings.
struct LiveRideSharePill: View {
    let isLive: Bool
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ripplePhase = false

    var body: some View {
        Button {
            guard !isDisabled else { return }
            Haptics.impact(.light)
            action()
        } label: {
            Group {
                if isLive {
                    ZStack {
                        Capsule()
                            .stroke(
                                Color(hex: 0x29B6F6).opacity(reduceMotion ? 0.35 : (ripplePhase ? 0.18 : 0.45)),
                                lineWidth: 2
                            )
                        Capsule()
                            .fill(Color(hex: 0x10283A))
                            .padding(3)
                        Capsule()
                            .stroke(Color(hex: 0x29B6F6).opacity(0.9), lineWidth: 1.5)
                            .padding(3)
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Color(hex: 0x29B6F6))
                    }
                    .frame(width: 104, height: 56)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 15, weight: .bold))
                        Text(LocalizationHelper.localized("Share"))
                            .font(.subheadline.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 104, minHeight: 56)
                    .frame(height: 56)
                    .background(Color(hex: 0x16A34A), in: Capsule())
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
        .accessibilityLabel(LocalizationHelper.localized(isLive ? "Live sharing" : "Share"))
        .accessibilityHint(LocalizationHelper.localized("Live sharing actions"))
        .onAppear {
            startRippleIfNeeded()
        }
        .onChange(of: isLive) { _, _ in
            startRippleIfNeeded()
        }
        .onChange(of: reduceMotion) { _, _ in
            startRippleIfNeeded()
        }
    }

    private func startRippleIfNeeded() {
        guard isLive, !reduceMotion else {
            ripplePhase = false
            return
        }
        ripplePhase = false
        withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
            ripplePhase = true
        }
    }
}

struct ActiveRideHUD: View {
    let trackingState: TrackingState
    let persona: RidePersona
    let isAutoPaused: Bool
    let isLiveSharing: Bool
    let isLiveShareStarting: Bool
    let isLiveShareAuthenticated: Bool
    let isOffline: Bool
    let duration: String
    let elapsedDuration: String
    let speedLabel: String
    let speedValue: String
    let speedUnit: String
    let speedAccessibilityValue: String
    var avgSpeedValue: String? = nil
    var avgSpeedAccessibilityValue: String? = nil
    var rideStartTime: Date? = nil
    let distanceValue: String
    let distanceUnit: String
    let distanceAccessibilityValue: String
    var showsStationaryHint: Bool = false
    var activeLiveViewers: Int = 0
    var liveRideActive: Bool = false
    var stopResetToken: Int = 0
    var onOpenLiveRideSheet: (() -> Void)? = nil
    let onPauseToggle: () -> Void
    let onStop: () -> Void
    let onStartShare: () -> Void
    let onStopShare: () -> Void
    let onShareLink: () -> Void
    let onCopyLink: () -> Void
    let onShareAuthRequired: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isTouchLocked: Bool = false
    @ScaledMetric(relativeTo: .largeTitle) private var heroValueSize: CGFloat = 34

    private var isPaused: Bool {
        trackingState == .paused || trackingState == .gpsLost || trackingState == .storageLow
    }

    private var usesPace: Bool {
        RideHudMetrics.usesPace(persona)
    }

    private var primaryMetricLabel: String {
        LocalizationHelper.localized(usesPace ? "Pace" : "Speed")
    }

    private var averageMetricLabel: String {
        LocalizationHelper.localized(usesPace ? "Avg Pace" : "Avg Speed")
    }

    private var resolvedAvgValue: String {
        if let avgSpeedValue { return avgSpeedValue }
        return usesPace ? "--" : "0.0"
    }

    private var resolvedAvgA11yValue: String {
        if let avgSpeedAccessibilityValue { return avgSpeedAccessibilityValue }
        return "\(resolvedAvgValue) \(speedUnit)"
    }

    private var headerLineText: String {
        let name = LocalizationHelper.localized(persona.displayName)
        if let startText = RideHudMetrics.formatStartTimeLabel(rideStartTime) {
            return "\(name) · \(startText)"
        }
        return name
    }

    var body: some View {
        VStack(spacing: 12) {
            // Row 1: Single-line "Walk · Started 8:15 AM" on the left; Lock icon on the right (`#artboard-Ride`).
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: persona.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(headerLineText)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if onOpenLiveRideSheet == nil {
                    LiveShareActionDrawer(
                        isActive: isLiveSharing,
                        isStarting: isLiveShareStarting,
                        isAuthenticated: isLiveShareAuthenticated,
                        activeViewers: activeLiveViewers,
                        compactSize: 44,
                        isDisabled: isTouchLocked,
                        onStart: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onStartShare() }
                        },
                        onStop: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onStopShare() }
                        },
                        onShare: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onShareLink() }
                        },
                        onCopy: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onCopyLink() }
                        },
                        onAuthRequired: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onShareAuthRequired() }
                        }
                    )
                }

                Button {
                    guard RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isTouchLocked = true
                    }
                } label: {
                    Image(systemName: isTouchLocked ? "lock.fill" : "lock")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isTouchLocked ? BrandColor.onWarning : .primary.opacity(0.85))
                        .frame(width: 44, height: 44)
                        .background {
                            if isTouchLocked {
                                Circle().fill(BrandColor.warning)
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isTouchLocked)
                .accessibilityLabel(LocalizationHelper.localized(isTouchLocked ? "Locked" : "Lock"))
            }
            .zIndex(20)

            // Row 2: Duration and Distance, large figures over subtle labels (`#artboard-Ride`).
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(duration)
                        .font(.system(size: min(heroValueSize, 40), weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(LocalizationHelper.localized("Duration"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LocalizationHelper.localized("Duration"))
                .accessibilityValue("\(duration), \(LocalizationHelper.formatted("Total %@", elapsedDuration))")

                VStack(alignment: .leading, spacing: 2) {
                    Text(distanceValue)
                        .font(.system(size: min(heroValueSize, 40), weight: .heavy, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(distanceUnit)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LocalizationHelper.localized("Distance"))
                .accessibilityValue(distanceAccessibilityValue)
            }

            // Row 3: Inline Pace/Avg (Walk/Run) or Speed/Avg (Cycle/Bike/Car/Auto). Never both (§15).
            // At accessibility text sizes, stack label under value so figures never truncate.
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                secondaryMetricItem(
                    value: speedValue,
                    label: "\(primaryMetricLabel) \(speedUnit)",
                    accessibilityLabel: primaryMetricLabel,
                    accessibilityValue: speedAccessibilityValue
                )
                secondaryMetricItem(
                    value: resolvedAvgValue,
                    label: "\(averageMetricLabel) \(speedUnit)",
                    accessibilityLabel: averageMetricLabel,
                    accessibilityValue: resolvedAvgA11yValue
                )
            }

            if showsStationaryHint {
                Text(LocalizationHelper.localized("Waiting for movement — start moving outdoors to record your route."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
            }

            if !isLiveShareAuthenticated {
                Text(LocalizationHelper.localized("Sign in to share your live location."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }

            // Row 4: Seamless split Pause/Stop slider + LiveRideSharePill (`#artboard-Ride`).
            ZStack {
                HStack(spacing: 10) {
                    UnifiedPauseStopSlider(
                        isPaused: isPaused,
                        isDisabled: isTouchLocked,
                        stopResetToken: stopResetToken,
                        onPauseToggle: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onPauseToggle() }
                        },
                        onStop: {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) { onStop() }
                        }
                    )

                    if let onOpenLiveRideSheet {
                        LiveRideSharePill(
                            isLive: liveRideActive || isLiveSharing,
                            isDisabled: isTouchLocked
                        ) {
                            if RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked) {
                                onOpenLiveRideSheet()
                            }
                        }
                    }
                }
                .opacity(isTouchLocked ? 0.35 : 1.0)
                .disabled(isTouchLocked)

                if isTouchLocked {
                    TouchLockGuardView(onUnlock: {
                        withAnimation(.spring(response: 0.3)) {
                            isTouchLocked = false
                        }
                    })
                }
            }
            .frame(height: 56)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            colorScheme == .dark ? Color(hex: 0x161B22) : Color(uiColor: .systemBackground),
            in: RoundedRectangle(cornerRadius: 24, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08),
                    lineWidth: 1
                )
        }
        .shadow(
            color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14),
            radius: 16,
            x: 0,
            y: 8
        )
    }

    @ViewBuilder
    private func secondaryMetricItem(
        value: String,
        label: String,
        accessibilityLabel: String,
        accessibilityValue: String
    ) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .layoutPriority(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
    }
}

/// Kept for any standalone chip preview; active map status pills now live in `ActiveRideMapStatusColumn`.
private struct RideStatusChips: View {
    let trackingState: TrackingState
    let persona: RidePersona
    let isAutoPaused: Bool
    let isLiveSharing: Bool
    let isOffline: Bool
    var isTouchLocked: Bool = false
    var onToggleTouchLock: (() -> Void)? = nil
    var onShareLink: (() -> Void)? = nil

    private var isPowerSaveActive: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let rawBattery = UIDevice.current.batteryLevel
        let battery = rawBattery >= 0 ? Int(rawBattery * 100) : 100
        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        return LiveSharingManager.isEffectivePowerSave(isOsLowPower: isLowPower, batteryLevel: battery)
    }

    var body: some View {
        CenteredFlowLayout(spacing: 8) {
            // Touch Lock Chip (TASK-350 / LOCK-01)
            if isTouchLocked {
                RideStatusChip(
                    title: LocalizationHelper.localized("Locked"),
                    systemImage: "lock.fill",
                    background: BrandColor.warning,
                    foreground: BrandColor.onWarning
                )
            } else if let onToggleTouchLock {
                Button(action: onToggleTouchLock) {
                    RideStatusChip(
                        title: LocalizationHelper.localized("Lock"),
                        systemImage: "lock.open.fill",
                        background: Color(uiColor: .secondarySystemBackground),
                        foreground: .primary
                    )
                }
                .buttonStyle(.plain)
            }

            RideStatusChip(
                title: LocalizationHelper.localized(persona.displayName),
                systemImage: persona.systemImage,
                background: BrandColor.warning,
                foreground: BrandColor.onWarning
            )

            if isAutoPaused || trackingState == .paused {
                RideStatusChip(
                    title: LocalizationHelper.localized(isAutoPaused ? "Auto Paused" : "Paused"),
                    systemImage: "pause.fill",
                    background: BrandColor.warning,
                    foreground: BrandColor.onWarning
                )
            }

            if isLiveSharing {
                if let onShareLink {
                    Button(action: onShareLink) {
                        RideStatusChip(
                            title: LocalizationHelper.localized("Live sharing"),
                            systemImage: "antenna.radiowaves.left.and.right",
                            background: BrandColor.cyanBright,
                            foreground: BrandColor.navy900
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    RideStatusChip(
                        title: LocalizationHelper.localized("Live sharing"),
                        systemImage: "antenna.radiowaves.left.and.right",
                        background: BrandColor.cyanBright,
                        foreground: BrandColor.navy900
                    )
                }

                if isPowerSaveActive {
                    RideStatusChip(
                        title: LocalizationHelper.localized("Power Saving"),
                        systemImage: "battery.25",
                        background: Color(red: 0.96, green: 0.62, blue: 0.04),
                        foreground: .black
                    )
                    .accessibilityLabel(LocalizationHelper.localized("Power saving mode active, location updates spaced out to conserve battery"))
                }
            }

            if isOffline {
                RideStatusChip(
                    title: LocalizationHelper.localized("Offline shield"),
                    systemImage: "shield.checkered",
                    background: BrandColor.success,
                    foreground: .white
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .contain)
    }
}

/**
 * TASK-350 (LOCK-01): TouchLockGuardView.
 * Translucent touch guard over HUD controls during active recording.
 * Requires a continuous 1.2-second hold with visual fill progress to unlock.
 */
private struct TouchLockGuardView: View {
    let onUnlock: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var lockController: TouchLockHoldController = {
        var controller = TouchLockHoldController()
        controller.lock()
        return controller
    }()
    @State private var timer: Timer? = nil

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 27, style: .continuous)
                .fill(Color(uiColor: .systemBackground).opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .stroke(BrandColor.cyanBright.opacity(0.7), lineWidth: 1.5)
                )

            // Fill progress
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 27, style: .continuous)
                    .fill(BrandColor.cyanBright.opacity(0.3))
                    .frame(width: max(0, geo.size.width * CGFloat(lockController.progress)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))

            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(BrandColor.cyanBright)
                Text(lockController.isHolding ? LocalizationHelper.localized("Unlocking...") : LocalizationHelper.localized("Hold 1.2s to unlock"))
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.primary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: 54)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard scenePhase == .active, lockController.beginHold() else { return }
                    startUnlockTimer()
                }
                .onEnded { _ in
                    cancelUnlockTimer()
                }
        )
        .onDisappear { cancelUnlockTimer() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancelUnlockTimer() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            cancelUnlockTimer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LocalizationHelper.localized("Unlock controls"))
        .accessibilityHint(LocalizationHelper.localized("Double-tap to unlock"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            triggerAccessibleUnlock()
        }
    }

    private func startUnlockTimer() {
        let startTime = Date()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { t in
            Task { @MainActor in
                guard timer === t else {
                    t.invalidate()
                    return
                }
                let elapsed = Date().timeIntervalSince(startTime)
                if lockController.tick(elapsed: elapsed) {
                    t.invalidate()
                    timer = nil
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    onUnlock()
                }
            }
        }
    }

    private func triggerAccessibleUnlock() {
        timer?.invalidate()
        timer = nil
        guard lockController.unlockViaAccessibility() else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        onUnlock()
    }

    private func cancelUnlockTimer() {
        timer?.invalidate()
        timer = nil
        withAnimation(.easeOut(duration: 0.2)) {
            lockController.cancelHold()
        }
    }
}

private struct RideStatusChip: View {
    let title: String
    let systemImage: String
    let background: Color
    let foreground: Color

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.caption.bold())
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 30)
            .background(background, in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
            .shadow(color: .black.opacity(0.14), radius: 3, y: 2)
    }
}

private struct CenteredFlowLayout: Layout {
    let spacing: CGFloat

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let proposedWidth = proposal.width ?? .infinity
        let rows = makeRows(maxWidth: proposedWidth, subviews: subviews)
        let contentWidth = rows.map(\.width).max() ?? 0
        let contentHeight = rows.map(\.height).reduce(0, +)
            + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(
            width: proposal.width ?? contentWidth,
            height: contentHeight
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = makeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY

        for row in rows {
            var x = bounds.minX + max(0, (bounds.width - row.width) / 2)
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func makeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let additionalWidth = row.indices.isEmpty ? size.width : spacing + size.width
            if !row.indices.isEmpty, row.width + additionalWidth > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.indices.append(index)
            row.width += row.indices.count == 1 ? size.width : spacing + size.width
            row.height = max(row.height, size.height)
        }

        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// The v1.9.3 stop slider (shvm, 29 Dec 18:14: "same old slider ... will slide till left end of the
/// button in pause also"). Equal halves; the whole red capsule slides over the pause half to the
/// left end; it commits at 75% of that travel. The 1.9.8 safety rules stay: touch lock, the pending
/// stop that cancels on lock, reset, background or leaving the screen, and "Stopping..." until the
/// stop is real.
internal enum RideStopSliderPolicy {
    static let completionFraction: CGFloat = 0.75
    static let stopCircleDiameter: CGFloat = 40
    /// A tap on the red half nudges it this far left, then it springs back.
    static let tapNudgeFraction: CGFloat = 0.35

    static func layout(availableWidth: CGFloat) -> (redWidth: CGFloat, pauseWidth: CGFloat, maxSlide: CGFloat) {
        let half = max(0, availableWidth) / 2
        return (half, half, max(1, half))
    }

    static func stopDragDistance(availableWidth: CGFloat) -> CGFloat {
        layout(availableWidth: availableWidth).maxSlide * completionFraction
    }

    static func shouldStop(translation: CGFloat, maxSlide: CGFloat) -> Bool {
        guard maxSlide > 0 else { return false }
        return -translation >= maxSlide * completionFraction
    }

    /// Where the red capsule's leading edge sits: the middle at rest, the left end when fully slid.
    static func redLeadingX(availableWidth: CGFloat, dragOffset: CGFloat) -> CGFloat {
        let sizing = layout(availableWidth: availableWidth)
        return sizing.pauseWidth + min(0, max(-sizing.maxSlide, dragOffset))
    }
}

struct UnifiedPauseStopSlider: View {
    let isPaused: Bool
    var isDisabled: Bool = false
    var stopResetToken: Int = 0
    let onPauseToggle: () -> Void
    let onStop: () -> Void
    /// Previews and render tests only: draws the slider slid this far left.
    var previewDragOffset: CGFloat? = nil
    var previewStopping: Bool = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0
    @State private var stopState = RideStopControlState()
    @State private var stopTask: Task<Void, Never>? = nil
    @State private var showsStopCover = false

    private var controlsEnabled: Bool {
        stopState.isInteractive(isTouchLocked: isDisabled)
    }

    private var shownOffset: CGFloat { previewDragOffset ?? dragOffset }
    private var showsStopped: Bool { previewStopping || (stopState.isPendingStop && showsStopCover) }

    var body: some View {
        GeometryReader { proxy in
            let sizing = RideStopSliderPolicy.layout(availableWidth: proxy.size.width)
            let totalWidth = max(0, proxy.size.width)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color(hex: 0x29B6F6))

                Button {
                    guard controlsEnabled else { return }
                    Haptics.impact(.medium)
                    onPauseToggle()
                } label: {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color(hex: 0x0A1924))
                        .frame(width: sizing.pauseWidth, height: 56)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!controlsEnabled)
                .accessibilityLabel(LocalizationHelper.localized(isPaused ? "Resume tracking" : "Pause tracking"))

                stopCapsule(maxSlide: sizing.maxSlide)
                    .frame(width: sizing.redWidth, height: 56)
                    .offset(x: RideStopSliderPolicy.redLeadingX(availableWidth: totalWidth, dragOffset: shownOffset))

                if showsStopped {
                    // After the commit the whole button turns red with the stop message.
                    ZStack {
                        Capsule().fill(BrandColor.destructiveDeep)
                        Label(LocalizationHelper.localized("Stopping..."), systemImage: "stop.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 12)
                    }
                    .frame(width: totalWidth, height: 56)
                    .transition(.opacity)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(width: totalWidth, height: 56)
            .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .onChange(of: isDisabled) { _, disabled in
            if disabled { cancelPendingStop() }
        }
        .onChange(of: stopResetToken) { _, _ in
            cancelPendingStop()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && stopTask != nil { cancelPendingStop() }
        }
        .onDisappear { cancelPendingStop() }
    }

    /// The whole red half: chevrons and the white stop circle move together.
    private func stopCapsule(maxSlide: CGFloat) -> some View {
        ZStack {
            Capsule().fill(Color(hex: 0xE53935))
            HStack(spacing: 7) {
                Image(systemName: "chevron.left.2")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Image(systemName: "stop.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color(hex: 0xE53935))
                    .frame(width: RideStopSliderPolicy.stopCircleDiameter, height: RideStopSliderPolicy.stopCircleDiameter)
                    .background(.white, in: Circle())
            }
        }
        .contentShape(Capsule())
        .gesture(
            // Global space: the capsule moves under the finger, so local translation would drift.
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    guard controlsEnabled else { return }
                    dragOffset = min(0, max(-maxSlide, value.translation.width))
                    if RideStopSliderPolicy.shouldStop(translation: dragOffset, maxSlide: maxSlide) {
                        requestStop(maxSlide: maxSlide)
                    }
                }
                .onEnded { _ in
                    guard controlsEnabled else { return }
                    // Released before 75%: always springs back.
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { dragOffset = 0 }
                }
        )
        .onTapGesture {
            guard controlsEnabled else { return }
            Haptics.selection()
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.16)) { dragOffset = -maxSlide * RideStopSliderPolicy.tapNudgeFraction }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                guard controlsEnabled else { return }
                withAnimation(.easeOut(duration: 0.22)) { dragOffset = 0 }
            }
        }
        .disabled(!controlsEnabled)
        .allowsHitTesting(controlsEnabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LocalizationHelper.localized("Stop tracking"))
        .accessibilityHint(LocalizationHelper.localized("Slide left to stop the ride"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            guard controlsEnabled else { return }
            requestStop(maxSlide: maxSlide)
        }
    }

    private func requestStop(maxSlide: CGFloat) {
        guard stopState.beginPendingStop(isTouchLocked: isDisabled) else { return }
        Haptics.notify(.warning)
        // Glide to the left end, then the whole button turns red.
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { dragOffset = -maxSlide }
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.12).delay(0.15)) { showsStopCover = true }
        stopTask?.cancel()
        stopTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            stopTask = nil
            guard stopState.completePendingStop(isTouchLocked: isDisabled) else {
                showsStopCover = false
                withAnimation(.easeOut(duration: 0.2)) { dragOffset = 0 }
                return
            }
            onStop()
        }
    }

    private func cancelPendingStop() {
        stopTask?.cancel()
        stopTask = nil
        stopState.cancelPending()
        showsStopCover = false
        withAnimation(.easeOut(duration: 0.2)) { dragOffset = 0 }
    }
}

struct LiveShareActionDrawer: View {
    let isActive: Bool
    let isStarting: Bool
    let isAuthenticated: Bool
    var activeViewers: Int = 0
    var compactSize: CGFloat? = nil
    var isDisabled: Bool = false
    let onStart: () -> Void
    let onStop: () -> Void
    let onShare: () -> Void
    let onCopy: () -> Void
    let onAuthRequired: () -> Void

    @State private var isOpen = false
    @State private var startedByUser = false
    /// TASK-428: the map-control button and speed-dial, behind `rx_live_controls_v2`.
    @State private var controlsV2 = FeatureFlagsManager.shared.isEnabled(.rxLiveControlsV2)

    var body: some View {
        Button {
            guard !isDisabled else { return }
            guard isAuthenticated else {
                onAuthRequired()
                return
            }
            guard !isStarting else { return }
            Haptics.selection()
            if isActive {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                    isOpen.toggle()
                }
            } else {
                isOpen = false
                onStart()
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if isStarting {
                        ProgressView().tint(BrandColor.navy900)
                    } else {
                        Image(systemName: baseSystemImage)
                            .font(controlsV2 ? .title2 : .title3.bold())
                            .dynamicTypeSize(...(controlsV2 ? Self.largestIconTypeSize : .accessibility5))
                    }
                }
                .foregroundStyle(controlsV2 ? v2Foreground : compactIdleForeground)
                .frame(width: buttonSize, height: buttonSize)
                .background(controlsV2 ? v2Background : AnyShapeStyle(baseBackground), in: Circle())
                .contentShape(Circle())
                .shadow(color: .black.opacity(controlsV2 ? 0.2 : 0), radius: 4, y: 2)

                if isActive, !isOpen {
                    if activeViewers > 0 {
                        Text(activeViewers > 99 ? "99+" : "\(activeViewers)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(BrandColor.primaryFill, in: Capsule())
                            .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                            .offset(x: 2, y: -2)
                    } else {
                        Circle()
                            .fill(BrandColor.destructive)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(.white, lineWidth: 1.5))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1.0)
        .accessibilityLabel(baseAccessibilityLabel)
        .onChange(of: isDisabled) { _, disabled in
            if disabled { isOpen = false }
        }
        .overlay {
            // TASK-428: a tap anywhere outside the speed-dial closes it, as Android's tap outside
            // and Back do. Between the button and the stack, so a tap on the button closes it too.
            // The catcher is far larger than any screen and centred on the button. VoiceOver skips
            // it and closes the stack with the button or the escape gesture.
            if isOpen, isAuthenticated, isActive, controlsV2 {
                Color.clear
                    .frame(width: Self.outsideTapCatcherSize, height: Self.outsideTapCatcherSize)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { isOpen = false } }
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isOpen, isAuthenticated, isActive, controlsV2 {
                speedDial
                    .offset(y: -(Self.v2Size + 12))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            } else if isOpen, isAuthenticated, isActive {
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(activeViewers > 0 ? BrandColor.success : BrandColor.cyanBright)
                            .frame(width: 8, height: 8)
                        Text(
                            activeViewers > 0
                                ? LocalizationHelper.formatted("%@ watching live", String(activeViewers))
                                : LocalizationHelper.localized("No viewers yet — link active")
                        )
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())

                    drawerButton(
                        systemImage: "square.and.arrow.up",
                        label: "Share link",
                        background: BrandColor.primaryFill,
                        foreground: .white,
                        action: onShare
                    )
                    drawerButton(
                        systemImage: "doc.on.doc",
                        label: "Copy link",
                        background: Color(uiColor: .secondarySystemGroupedBackground),
                        foreground: .primary,
                        action: onCopy
                    )
                    drawerButton(
                        systemImage: "stop.fill",
                        label: "Stop sharing",
                        background: Color(.systemRed).opacity(0.18),
                        foreground: BrandColor.destructiveText,
                        action: onStop
                    )
                }
                .padding(6)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
                .offset(y: -60)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(20)
            }
        }
        .frame(width: buttonSize, height: buttonSize)
        .zIndex(20)
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)) { _ in
            controlsV2 = FeatureFlagsManager.shared.isEnabled(.rxLiveControlsV2)
        }
        .onChange(of: isStarting) { _, starting in
            if starting {
                isOpen = false
                startedByUser = true
            }
        }
        .onChange(of: isActive) { _, active in
            if active, startedByUser {
                // One tap saved: link is ready, so open the drawer and copy it immediately.
                startedByUser = false
                withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) { isOpen = true }
                onCopy()
            } else {
                isOpen = false
                if !active { startedByUser = false }
            }
        }
    }

    // MARK: TASK-428 speed-dial (rx_live_controls_v2)

    /// The map-control size; the shipped button is 54 pt.
    static let v2Size: CGFloat = 48
    /// Icons grow with Dynamic Type only this far, so they stay inside their 48 pt circles.
    static let largestIconTypeSize: DynamicTypeSize = .xxLarge
    /// Twice the longest screen side on any iPhone or iPad, so the catcher reaches every edge.
    static let outsideTapCatcherSize: CGFloat = 4000
    private var buttonSize: CGFloat { compactSize ?? (controlsV2 ? Self.v2Size : 54) }

    /// State shows as colour: the map-control material while idle, sky blue while sharing.
    private var v2Background: AnyShapeStyle {
        if !isAuthenticated { return AnyShapeStyle(Color(.systemGray3).opacity(0.7)) }
        if isOpen { return AnyShapeStyle(Color(.systemGray4)) }
        if isActive || isStarting { return AnyShapeStyle(BrandColor.cyanBright) }
        return AnyShapeStyle(.regularMaterial)
    }

    private var v2Foreground: Color {
        if !isAuthenticated { return .secondary }
        if isOpen { return .primary }
        if isActive || isStarting { return BrandColor.navy900 }
        return .primary
    }

    /// Viewer status, then the actions as map-control circles with caption chips, Stop on top.
    private var speedDial: some View {
        LiveShareSpeedDialStack(
            activeViewers: activeViewers,
            onAction: { action in
                Haptics.impact(.medium)
                withAnimation(.easeOut(duration: 0.18)) { isOpen = false }
                switch action {
                case .share: onShare()
                case .copy: onCopy()
                case .stop: onStop()
                }
            },
            onClose: { withAnimation(.easeOut(duration: 0.18)) { isOpen = false } }
        )
    }

    private var baseSystemImage: String {
        if !isAuthenticated { return "person.crop.circle.badge.exclamationmark" }
        if isOpen { return "xmark" }
        return "antenna.radiowaves.left.and.right"
    }

    private var compactIdleForeground: Color {
        if compactSize != nil && isAuthenticated && !isActive && !isStarting && !isOpen {
            return .primary
        }
        return BrandColor.navy900
    }

    private var baseBackground: Color {
        if !isAuthenticated { return Color(.systemGray3).opacity(0.7) }
        if isActive || isStarting { return BrandColor.cyanBright }
        if isOpen { return Color(.systemGray4) }
        return compactSize != nil ? Color(uiColor: .secondarySystemGroupedBackground) : Color(.systemGray3)
    }

    private var baseAccessibilityLabel: String {
        if !isAuthenticated { return LocalizationHelper.localized("Sign in to share your live location.") }
        if isStarting { return LocalizationHelper.localized("Starting live sharing") }
        if isOpen { return LocalizationHelper.localized("Close live sharing actions") }
        if isActive { return LocalizationHelper.localized("Live sharing actions") }
        return LocalizationHelper.localized("Start live location sharing")
    }

    private func drawerButton(
        systemImage: String,
        label: String,
        background: Color,
        foreground: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.impact(.medium)
            withAnimation(.easeOut(duration: 0.18)) { isOpen = false }
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.subheadline.bold())
                Text(LocalizationHelper.localized(label))
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(background, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizationHelper.localized(label))
    }
}

/// TASK-428: the Live Share speed-dial's actions, in the two orders the spec sets.
nonisolated enum LiveShareSpeedDialAction: CaseIterable, Hashable {
    case share, copy, stop

    /// Top to bottom on screen. Stop is farthest from the thumb, which rests on the button below.
    static let visualOrder: [Self] = [.stop, .copy, .share]
    /// The order screen readers use: the order of use, not the visual stack.
    static let readingOrder: [Self] = [.share, .copy, .stop]
    /// The viewer status is read before every action.
    static let statusSortPriority = Double(readingOrder.count + 1)

    /// SwiftUI reads higher priorities first.
    var accessibilitySortPriority: Double {
        Double(Self.readingOrder.count - (Self.readingOrder.firstIndex(of: self) ?? 0))
    }

    /// Existing strings only (TASK-428).
    var labelKey: String {
        switch self {
        case .share: "Share link"
        case .copy: "Copy link"
        case .stop: "Stop sharing"
        }
    }

    var systemImage: String {
        switch self {
        case .share: "square.and.arrow.up"
        case .copy: "doc.on.doc"
        case .stop: "stop.fill"
        }
    }

    var isDestructive: Bool { self == .stop }
}

/// TASK-428: the speed-dial drawn above the Live Share button: viewer status, then Stop (farthest
/// from the thumb, extra 8 pt gap), Copy, Share. VoiceOver reads status, Share, Copy, Stop.
struct LiveShareSpeedDialStack: View {
    let activeViewers: Int
    let onAction: (LiveShareSpeedDialAction) -> Void
    let onClose: () -> Void

    /// The stack's own width. It sits in an overlay on the 48 pt button, which offers only the
    /// button's width; without this the captions truncate to nothing.
    static let width: CGFloat = 280

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(activeViewers > 0 ? BrandColor.success : BrandColor.cyanBright)
                    .frame(width: 8, height: 8)
                Text(
                    activeViewers > 0
                        ? LocalizationHelper.formatted("%@ watching live", String(activeViewers))
                        : LocalizationHelper.localized("No viewers yet — link active")
                )
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(LiveShareSpeedDialAction.statusSortPriority)

            ForEach(LiveShareSpeedDialAction.visualOrder, id: \.self) { action in
                speedDialRow(action)
                    .padding(.bottom, action.isDestructive ? 8 : 0)
                    .accessibilitySortPriority(action.accessibilitySortPriority)
            }
        }
        .frame(width: Self.width, alignment: .trailing)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { onClose() }
    }

    private func speedDialRow(_ action: LiveShareSpeedDialAction) -> some View {
        let label = LocalizationHelper.localized(action.labelKey)
        let tint: Color = action.isDestructive ? BrandColor.destructiveText : .primary
        return Button {
            onAction(action)
        } label: {
            HStack(spacing: 8) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
                Image(systemName: action.systemImage)
                    .font(.title3)
                    .dynamicTypeSize(...LiveShareActionDrawer.largestIconTypeSize)
                    .frame(width: LiveShareActionDrawer.v2Size, height: LiveShareActionDrawer.v2Size)
                    .background(.regularMaterial, in: Circle())
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            }
            .foregroundStyle(tint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
    }
}

nonisolated enum QuickActivityModePolicy {
    static let orderedPersonas: [RidePersona] = [.auto, .carDrive, .bikeDrive, .walk, .cycling, .run]

    static func resolveTap(current: RidePersona, tapped: RidePersona) -> RidePersona? {
        tapped != current ? tapped : nil
    }

    static func shouldAutoExpand(
        isSummaryResolved: Bool,
        lifetimeActivityCount: Int,
        selectedPersona: RidePersona,
        hasInteractedThisSession: Bool
    ) -> Bool {
        isSummaryResolved && lifetimeActivityCount == 0 && selectedPersona == .auto && !hasInteractedThisSession
    }
}

private struct QuickActivityModeStrip: View {
    let selectedPersona: RidePersona
    var isExpanded: Bool = true
    var onToggleExpanded: () -> Void = {}
    let onSelectPersona: (RidePersona) -> Void

    var body: some View {
        Group {
            if !isExpanded {
                Button(action: onToggleExpanded) {
                    HStack(spacing: 6) {
                        Image(systemName: selectedPersona.systemImage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BrandColor.primaryFill)
                        Text(LocalizationHelper.localized(selectedPersona.displayName))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(
                        Color(uiColor: .secondarySystemGroupedBackground),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(LocalizationHelper.localized(selectedPersona.displayName))
                .accessibilityHint(LocalizationHelper.localized("Change activity"))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(QuickActivityModePolicy.orderedPersonas, id: \.self) { persona in
                            let isSelected = persona == selectedPersona
                            Button {
                                onSelectPersona(persona)
                            } label: {
                                Label(
                                    LocalizationHelper.localized(persona.displayName),
                                    systemImage: persona.systemImage
                                )
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(
                                    isSelected
                                        ? BrandColor.primaryFill
                                        : Color(uiColor: .tertiarySystemGroupedBackground),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .strokeBorder(
                                            isSelected ? Color.clear : Color.primary.opacity(0.12),
                                            lineWidth: 1
                                        )
                                )
                                .foregroundStyle(isSelected ? BrandColor.onPrimary : .primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(.horizontal, 8)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

nonisolated enum RadialStartPersonaPolicy {
    static func selection(
        hovered: RidePersona?,
        didDrag: Bool,
        releasedInsideCenter: Bool,
        preselected: RidePersona
    ) -> RidePersona? {
        if let hovered { return hovered }
        return !didDrag && releasedInsideCenter ? preselected : nil
    }
}

struct RadialStartTrackingControl: View {
    @Binding var launchState: RideStartLaunchState
    var preselectedPersona: RidePersona = .auto
    var showEmbeddedPersonaButton: Bool = true
    var onOpenAllPersonas: () -> Void = {}
    /// The drag path's undo. `4dd9d41` restored the abort *behaviour* here — a centre press inside
    /// the 420 ms non-persona-choice window cancels — but not the callback it reports through, so
    /// the file has not compiled since. Same defect the Android side carried, and the same fix.
    var onAbort: (RideStartAbortMethod) -> Void = { _ in }
    var onInteractionActiveChange: (Bool) -> Void = { _ in }
    var onCommit: (RidePersona) -> Void

    @State private var isExpanded = false
    @State private var hoveredPersona: RidePersona?
    @State private var pendingPersona: RidePersona = .auto
    @State private var didExceedTouchSlop = false
    @State private var consumingLaunchGesture = false
    @State private var gestureStartedOnControl = false

    private let personas: [RidePersona] = [.walk, .run, .cycling, .bikeDrive, .carDrive]
    private let angles: [Double] = [160, 125, 90, 55, 20]
    private let radius: CGFloat = 108

    var body: some View {
        GeometryReader { proxy in
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height - 50)
            let showPersonas = isExpanded || launchState.isPending

            ZStack {
                if showEmbeddedPersonaButton && !showPersonas {
                    Button(action: onOpenAllPersonas) {
                        Label(LocalizationHelper.localized(preselectedPersona.displayName),
                            systemImage: "chevron.down")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint(LocalizationHelper.localized("Change activity"))
                    .position(x: center.x, y: center.y - 80)
                }
                ForEach(Array(personas.enumerated()), id: \.element) { index, persona in
                    Button {
                        startPersonaImmediately(persona)
                    } label: {
                        Image(systemName: persona.systemImage)
                            .font(.system(size: 23, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(
                                hoveredPersona == persona ? BrandColor.primaryFill : BrandColor.primaryFill.opacity(0.68),
                                in: Circle()
                            )
                            .overlay {
                                if hoveredPersona == persona {
                                    Circle().stroke(.white, lineWidth: 2)
                                }
                            }
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                            .scaleEffect(hoveredPersona == persona ? 1.16 : 1)
                    }
                    .buttonStyle(.plain)
                    .opacity(showPersonas ? 1 : 0)
                    .position(optionPosition(index: index, center: center))
                    .disabled(!showPersonas)
                    .accessibilityHidden(!showPersonas)
                    .accessibilityLabel(LocalizationHelper.localized(persona.displayName))
                }

                if launchState.isPending {
                    Button(LocalizationHelper.localized("Change activity")) {
                        launchState.reset()
                        resetInteraction()
                        onOpenAllPersonas()
                    }
                    .buttonStyle(.bordered)
                    .position(x: center.x, y: 28)
                }

                VStack(spacing: 3) {
                    Image(systemName: centerImage)
                        .font(.system(size: 31, weight: .bold))
                    if let centerLabelPersona {
                        Text(LocalizationHelper.localized(centerLabelPersona.displayName))
                            .font(.caption2.bold())
                            .lineLimit(1)
                    }
                }
                .foregroundColor(.white)
                .frame(width: 92, height: 92)
                .background(BrandColor.primaryFill.gradient)
                .clipShape(Circle())
                .scaleEffect(launchState.isPending || hoveredPersona != nil ? 1.06 : 1)
                .shadow(color: BrandColor.primaryFill.opacity(0.4), radius: 10, x: 0, y: 5)
                .overlay {
                    if launchState.isPending {
                        Circle()
                            .stroke(BrandColor.primaryFill.opacity(0.45), lineWidth: 2)
                            .scaleEffect(1.35)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .position(center)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("radialStart"))
                        .onChanged { value in
                            handleDragChanged(value, center: center)
                        }
                        .onEnded { value in
                            handleDragEnded(value, center: center)
                        }
                )
                .accessibilityLabel(LocalizationHelper.localized("Start tracking"))
                .accessibilityValue(LocalizationHelper.localized(
                    (hoveredPersona ?? preselectedPersona).displayName
                ))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    if launchState.isPending {
                        commitPendingLaunch()
                    } else {
                        beginLaunch(preselectedPersona, awaitsPersonaChoice: true)
                    }
                }
                .accessibilityActions {
                    Button(LocalizationHelper.localized("Auto")) { startPersonaImmediately(.auto) }
                    ForEach(personas, id: \.self) { persona in
                        Button(LocalizationHelper.localized(persona.displayName)) { startPersonaImmediately(persona) }
                    }
                }
            }
            .coordinateSpace(name: "radialStart")
        }
        .frame(width: 300, height: 260)
        .onChange(of: isExpanded || launchState.isPending, initial: true) { _, active in
            onInteractionActiveChange(active)
        }
        .task(id: launchState.pendingToken) {
            guard let token = launchState.pendingToken else { return }
            let persona = pendingPersona
            do {
                let delay = launchState.awaitsPersonaChoice
                    ? RideStartAbortPolicy.personaChoiceWindow
                    : RideStartAbortPolicy.preCommitDelay
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard launchState.pendingToken == token else { return }
            if launchState.awaitsPersonaChoice {
                // A bloom is an invitation, not consent to start. Lapsing only retracts it and
                // must not emit pre-commit-abort telemetry.
                launchState.reset()
                resetInteraction()
                return
            }
            guard launchState.commit(observedToken: token) else { return }
            onCommit(persona)
        }
    }

    private var centerImage: String {
        if launchState.isPending { return pendingPersona.systemImage }
        if let hoveredPersona { return hoveredPersona.systemImage }
        if isExpanded { return "xmark" }
        return "play.fill"
    }

    private var centerLabelPersona: RidePersona? {
        if launchState.isPending { return nil }
        if let hoveredPersona { return hoveredPersona }
        return nil
    }

    private func optionPosition(index: Int, center: CGPoint) -> CGPoint {
        let radians = angles[index] * .pi / 180
        return CGPoint(
            x: center.x + radius * CGFloat(cos(radians)),
            y: center.y - radius * CGFloat(sin(radians))
        )
    }

    private func handleDragChanged(_ value: DragGesture.Value, center: CGPoint) {
        if consumingLaunchGesture { return }

        if launchState.isPending {
            guard distance(value.location, center) <= 54,
                  let token = launchState.pendingToken else { return }

            if launchState.awaitsPersonaChoice {
                let persona = pendingPersona
                guard launchState.commit(observedToken: token) else { return }
                consumingLaunchGesture = true
                Haptics.impact(.medium)
                onCommit(persona)
            } else {
                guard launchState.abort(observedToken: token) else { return }
                consumingLaunchGesture = true
                Haptics.notify(.warning)
                onAbort(.preCommit)
            }
            return
        }

        if !gestureStartedOnControl {
            guard distance(value.startLocation, center) <= 54 else { return }
            gestureStartedOnControl = true
        }

        if !isExpanded {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.76)) {
                isExpanded = true
            }
            Haptics.impact(.medium)
        }

        didExceedTouchSlop = didExceedTouchSlop || distance(value.location, value.startLocation) > 10
        let nextHovered = personas.enumerated()
            .map { ($0.element, distance(value.location, optionPosition(index: $0.offset, center: center))) }
            .filter { $0.1 <= 38 }
            .min { $0.1 < $1.1 }?.0

        if nextHovered != hoveredPersona {
            hoveredPersona = nextHovered
            if nextHovered != nil { Haptics.selection() }
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, center: CGPoint) {
        if consumingLaunchGesture {
            consumingLaunchGesture = false
            resetInteraction()
            return
        }
        guard gestureStartedOnControl else { return }
        guard !launchState.isPending else { return }

        let selected = RadialStartPersonaPolicy.selection(
            hovered: hoveredPersona,
            didDrag: didExceedTouchSlop,
            releasedInsideCenter: distance(value.location, center) <= 54,
            preselected: preselectedPersona
        )

        if let selected {
            beginLaunch(
                selected,
                awaitsPersonaChoice: !didExceedTouchSlop && hoveredPersona == nil
            )
        } else { resetInteraction() }
    }

    private func beginLaunch(_ persona: RidePersona, awaitsPersonaChoice: Bool = false) {
        guard !launchState.isPending else { return }
        pendingPersona = persona
        launchState.begin(awaitsPersonaChoice: awaitsPersonaChoice)
        resetInteraction()
        Haptics.impact(.medium)
    }

    private func commitPendingLaunch() {
        guard let token = launchState.pendingToken else { return }
        let persona = pendingPersona
        guard launchState.commit(observedToken: token) else { return }
        resetInteraction()
        Haptics.impact(.medium)
        onCommit(persona)
    }

    private func startPersonaImmediately(_ persona: RidePersona) {
        launchState.reset()
        pendingPersona = persona
        resetInteraction()
        Haptics.impact(.medium)
        onCommit(persona)
    }

    private func resetInteraction() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            isExpanded = false
            hoveredPersona = nil
        }
        didExceedTouchSlop = false
        gestureStartedOnControl = false
    }

    private func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }
}

/// TASK-474: restarts the group camera's 5 s switching when it starts, stops, or a GPS tap
/// jumps views.
private struct GroupCameraKey: Equatable {
    let running: Bool
    let taps: Int
}

/// What 2027 Home opens full screen in place of a tab (shvm 26 Dec 15:23).
private enum WorldFullScreen: String, Identifiable {
    case history, settings
    var id: String { rawValue }
}
