//
//  ContentView.swift
//  track-me-ios
//
//  Created by Shivam Singh on 22/06/26.
//

import Combine
import SwiftUI
import SwiftData
import UIKit

struct ContentView: View {
    // B2: shared foreground trigger (scenePhase) — parity with Android MainActivity.onResume.
    @Environment(\.scenePhase) private var scenePhase
    @Bindable private var recapCoordinator = WeeklyRecapCoordinator.shared
    @ObservedObject private var updateManager = AppUpdateManager.shared
    @ObservedObject private var ageSignalManager = AgeSignalManager.shared
    @Environment(\.modelContext) private var modelContext
    private var trackingManager = TrackingManager.shared
    @Bindable private var groupRide = GroupRideManager.shared
    @Bindable private var recapOpen = RecapOpenRequest.shared
    @Bindable private var liveRideJoin = LiveRideJoinRequest.shared
    @Bindable private var trustedWatchers = TrustedWatchersManager.shared
    // SCOPE_1.8.7 §6.3: the in-app half of an operator broadcast. Held here rather than inside a
    // tab because a broadcast is about the app, not about riding — it has to reach someone who
    // opens straight into History or Settings too.
    @Bindable private var broadcasts = BroadcastStore.shared
    @Bindable private var bulletin = BulletinStore.shared
    @State private var selectedTab: AppTab = .home
    /// TASK-456/461 (SCOPE_1.9.8 §6): Classic or Gamified Home, remembered on the device.
    @State private var homeView: HomeViewKind = HomeViewChoice.effective()
    /// TASK-470: Classic's tab bar, Home · History · You (§6), once the layout is on.
    @State private var classicLayoutOn = ClassicHomeLayout.isOn(
        homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld), forced: HomeViewStore().forced
    )
    @State private var showsHomeToggle = HomeViewChoice.showsToggle(
        flagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld), forced: HomeViewStore().forced
    )
    @State private var reportedLaunchView = false
    @State private var visitClock = HomeViewVisitClock()
    @State private var tabScrollToTopRequest = 0
    // TASK-226. Per-tab so double-tapping History cannot pop Settings as a side effect.
    @State private var tabDoubleTap = TabDoubleTapDetector()
    @State private var tabPopToRootRequest: [AppTab: Int] = [:]
    @AppStorage(OnboardingGate.stateKey) private var onboardingStateRaw = OnboardingState.legacy.rawValue

    private var onboardingState: OnboardingState {
        OnboardingState(rawValue: onboardingStateRaw) ?? .legacy
    }

    /// Starts or ends a timed visit to Home (`home_view_session`) after anything it reads changes.
    private func updateHomeVisit(onScreen: Bool = true) {
        let visible = HomeViewVisitClock.visibleView(
            homeView,
            onHomeTab: onScreen && selectedTab == .home,
            appActive: scenePhase == .active,
            recording: trackingManager.state != .idle,
            flagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld)
        )
        if let session = visitClock.update(visibleView: visible, now: ProcessInfo.processInfo.systemUptime) {
            TelemetryManager.shared.trackHomeView(session)
        }
    }

    /// The toggle's binding. Only the person's own switch reports `home_view_switched`; the
    /// re-read on return to the app sets `homeView` directly and reports nothing.
    private var toggledHomeView: Binding<HomeViewKind> {
        Binding(
            get: { homeView },
            set: { view in
                HomeViewTelemetry.toggled(
                    from: homeView, to: view, flagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld)
                ).forEach { TelemetryManager.shared.trackHomeView($0) }
                HomeViewChoice.personSwitched(to: view)
                homeView = view
            }
        )
    }

    /// Left to right, as the tab bar shows them. With Live ride on (`rx_live_ride` and the iOS
    /// screens, TASK-468) the Community tab goes (§14).
    private var mainTabOrder: [AppTab] {
        ClassicHomeLayout.tabs(liveRideOn: LiveRideAvailability.isOn())
    }

    private var mainTabs: some View {
        TabView(selection: $selectedTab) {
            HomeView(
                onNavigateHistory: { selectedTab = .history },
                onNavigateCommunity: { openCommunityTab() },
                onNavigateSettings: { selectedTab = .settings },
                homeView: toggledHomeView,
                showsHomeToggle: showsHomeToggle,
                scrollToTopRequest: tabScrollToTopRequest,
                popToRootRequest: tabPopToRootRequest[.home] ?? 0
            )
            .tabItem { Label("Home", systemImage: classicLayoutOn ? "house" : "house.fill") }
            .tag(AppTab.home)

            HistoryView(
                scrollToTopRequest: tabScrollToTopRequest,
                popToRootRequest: tabPopToRootRequest[.history] ?? 0
            )
            .tabItem { Label("History", systemImage: classicLayoutOn ? "clock" : "clock.fill") }
            .tag(AppTab.history)

            if mainTabOrder.contains(.community) {
                CommunityView()
                    .tabItem { Label(LocalizationHelper.localized("Community"), systemImage: "person.2.fill") }
                    .tag(AppTab.community)
            }

            SettingsView(popToRootRequest: tabPopToRootRequest[.settings] ?? 0)
                .tabItem {
                    Label(
                        LocalizationHelper.localized(ClassicHomeLayout.settingsTabTitleKey(layoutOn: classicLayoutOn)),
                        systemImage: ClassicHomeLayout.settingsTabIcon(layoutOn: classicLayoutOn)
                    )
                }
                // §6.1.7: "a subtle unread badge". A dot rather than a count — a number turns a
                // feed of things the app happened to notice into a queue the reader owes something
                // to, which is the pressure the interruption budget exists to avoid. SwiftUI's
                // .badge shows a dot for an empty string and nothing at all for nil.
                .badge(bulletin.unread().isEmpty ? nil : "")
                .tag(AppTab.settings)
        }
        .onAppear { applyTabBarAppearance() }
        .onChange(of: classicLayoutOn) { _, _ in applyTabBarAppearance() }
        .onAppear { reportHomeView() }
        .onAppear { updateHomeVisit() }
        .onDisappear { updateHomeVisit(onScreen: false) }
        .onChange(of: selectedTab) { _, _ in updateHomeVisit() }
        .onChange(of: homeView) { _, _ in updateHomeVisit() }
        .onChange(of: scenePhase) { _, _ in updateHomeVisit() }
        .onChange(of: trackingManager.state) { _, _ in updateHomeVisit() }
        .onChange(of: scenePhase) { _, phase in
            // The flag can change while the app is away; off shows Classic and hides the toggle.
            if phase == .active { applyHomeWorldFlag() }
        }
        // And while it's in front: the kill switch works without leaving the app.
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification).receive(on: RunLoop.main)) { _ in
            if scenePhase == .active { applyHomeWorldFlag() }
        }
        .background(TabBarReselectObserver { index in
            // §4.4's scroll-to-top is unchanged and still fires first; TASK-226 sits on top of it.
            tabScrollToTopRequest += 1
            guard tabDoubleTap.tap(index: index, now: ProcessInfo.processInfo.systemUptime),
                  let tab = mainTabOrder[safe: index] else { return }
            // The tab's main page, guaranteed: drop whatever is still above its root.
            tabPopToRootRequest[tab, default: 0] += 1
        })
    }

    /// Community, or Home when Live ride has taken its tab away (§14; a group status alert can
    /// still ask for it during a Live ride).
    private func openCommunityTab() {
        selectedTab = ClassicHomeLayout.reachable(.community, in: mainTabOrder)
    }

    static func tabBarAppearance(classicLayoutOn: Bool) -> (standard: UITabBarAppearance, scrollEdge: UITabBarAppearance?) {
        let appearance = UITabBarAppearance()
        guard classicLayoutOn else {
            appearance.configureWithDefaultBackground()
            return (standard: appearance, scrollEdge: nil)
        }
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 17 / 255, green: 24 / 255, blue: 39 / 255, alpha: 1)
                : .white
        }
        appearance.shadowColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.08)
                : UIColor.black.withAlphaComponent(0.10)
        }
        let selected = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 41 / 255, green: 182 / 255, blue: 246 / 255, alpha: 1)
                : UIColor(red: 0, green: 119 / 255, blue: 182 / 255, alpha: 1)
        }
        // Dark slate grey for WCAG AA contrast on white (#475569 = 7.58:1) and dark (#94A3B8 = 6.26:1).
        let normal = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 148 / 255, green: 163 / 255, blue: 184 / 255, alpha: 1)
                : UIColor(red: 71 / 255, green: 85 / 255, blue: 105 / 255, alpha: 1)
        }
        for layout in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance] {
            layout.selected.iconColor = selected
            layout.selected.titleTextAttributes = [.foregroundColor: selected]
            layout.normal.iconColor = normal
            layout.normal.titleTextAttributes = [.foregroundColor: normal]
        }
        return (standard: appearance, scrollEdge: appearance)
    }

    private func applyTabBarAppearance() {
        let resolved = Self.tabBarAppearance(classicLayoutOn: classicLayoutOn)
        UITabBar.appearance().standardAppearance = resolved.standard
        UITabBar.appearance().scrollEdgeAppearance = resolved.scrollEdge
    }

    /// Re-reads `rx_home_world`: the view shown, the layout and the toggle. Writes nothing; only a
    /// person's own switch is remembered (`HomeViewChoice.personSwitched`).
    private func applyHomeWorldFlag() {
        homeView = HomeViewChoice.effective()
        classicLayoutOn = ClassicHomeLayout.isOn(
            homeWorldFlagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld), forced: HomeViewStore().forced
        )
        selectedTab = ClassicHomeLayout.reachable(selectedTab, in: mainTabOrder)
        showsHomeToggle = HomeViewChoice.showsToggle(
            flagOn: FeatureFlagsManager.shared.isEnabled(.rxHomeWorld), forced: HomeViewStore().forced
        )
        reportHomeView()
    }

    /// The assignment, then the launch's `home_view_shown`. Tried at launch, on return to the app
    /// and when the flag changes, so a late flag or a later yes to analytics still counts.
    private func reportHomeView() {
        let flagOn = FeatureFlagsManager.shared.isEnabled(.rxHomeWorld)
        HomeViewStore().deliverAssignment(flagOn: flagOn, policyConfirmed: HomeViewChoice.assignmentPolicyConfirmed,
                                          send: { TelemetryManager.shared.trackHomeView($0) })
        // Once per launch, though the tabs can appear again (after onboarding, say), and only once
        // the flag is on: a flag that arrives later still reports the view shown.
        guard flagOn, !reportedLaunchView else { return }
        reportedLaunchView = true
        HomeViewTelemetry.atLaunch(homeView, flagOn: flagOn, assignment: nil)
            .forEach { TelemetryManager.shared.trackHomeView($0) }
    }

    var body: some View {
        Group {
            if ageSignalManager.decision == .blocked {
                AgeRestrictedView()
            } else if ageSignalManager.decision == nil {
                AgeSignalCheckingView()
            } else if onboardingState == .pending {
                OnboardingView { outcome in
                    OnboardingGate.complete(outcome)
                    // Land on Home with a real default, without turning the CTA into a location
                    // permission trap or starting a recording before the user's next gesture.
                    trackingManager.selectedPersona = outcome.selectedPersona
                    DashboardPersonaPreference.recordOnboardingFallback(outcome.selectedPersona)
                    onboardingStateRaw = OnboardingState.done.rawValue
                    try? OnboardingSampleRideSeeder.seedIfNeeded(
                        context: modelContext,
                        onboardingState: .done,
                        title: LocalizationHelper.localized("Sample ride")
                    )
                }
            } else {
                VStack(spacing: 0) {
                    // Only the newest unread one. A stack of banners is a wall, and an operator
                    // with three outstanding notices has a bigger problem than the UI can solve.
                    if let broadcast = broadcasts.unread(
                        release: OperatorBroadcastReceiver.currentRelease()
                    ).first {
                        BroadcastBanner(broadcast: broadcast) {
                            broadcasts.markSeen(createdAtMillis: broadcast.createdAtMillis)
                        }
                    }
                    mainTabs
                }
            }
        }
        .sheet(item: $recapCoordinator.pending, onDismiss: {
            // TASK-119: prompt 30 requires acknowledging on ANY *user* dismissal. A gate-driven
            // park (the moment stopped being calm) is not a dismissal — it must leave the week
            // un-acked so the recap returns at the next calm check.
            guard !recapCoordinator.consumeGatePark() else { return }
            Task { await recapCoordinator.acknowledge() }
        }) { recap in
            WeeklyRecapView(recap: recap) {
                recapCoordinator.pending = nil
            }
        }
        // TASK-468: the join sheet for a Live ride link. Like Android it hides on Settings, where
        // Sign in sends the rider, and returns when they leave with the invitation still pending.
        .sheet(item: Binding(
            get: { selectedTab == .settings ? nil : liveRideJoin.pending },
            set: { if $0 == nil && selectedTab != .settings { liveRideJoin.consume() } }
        )) { pending in
            LiveRideJoinHost(
                invite: pending.invite,
                onSignIn: { selectedTab = .settings },
                onFinished: { liveRideJoin.consume() }
            )
        }
        .task { await recapCoordinator.check() }
        // TASK-119: a recap queued while idle must not stay on screen if tracking starts moments
        // later (a restored ride resuming after launch is the realistic case). Parity with the
        // Android `HomeScreen` render-time guard.
        .onChange(of: trackingManager.state) { _, _ in
            recapCoordinator.parkIfNotCalm()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await recapCoordinator.check() }
                FirestoreSyncManager.shared.syncOnForegroundIfDue()
                BroadcastSubscription.sync()
                Task { await WeeklyRecapScheduler.refresh() }
                Task { _ = await updateManager.checkForUpdate() }
                Task { _ = await trustedWatchers.refreshInbox() }
            }
        }
        .onChange(of: trustedWatchers.pendingWatcherInvite, initial: true) { _, invite in
            if invite != nil { selectedTab = .home }
        }
        .onChange(of: trustedWatchers.pendingOpenSessionId, initial: true) { _, sessionId in
            if sessionId != nil { selectedTab = .home }
        }
        .onChange(of: groupRide.pendingJoinCode, initial: true) { _, code in
            if code != nil { openCommunityTab() }
        }
        .onChange(of: groupRide.pendingJoinToken, initial: true) { _, token in
            if token != nil { openCommunityTab() }
        }
        .onChange(of: groupRide.communityNavigationRequest) { _, _ in
            openCommunityTab()
        }
        // TASK-465: a tapped recap reminder opens History's recap sheet.
        .onChange(of: recapOpen.pendingPeriod, initial: true) { _, period in
            if period != nil { selectedTab = .history }
        }
        .onChange(of: groupRide.mapFocusRequest) { _, _ in
            selectedTab = .home
        }
        .sheet(isPresented: Binding(
            get: { onboardingState != .pending && updateManager.updateInfo != nil && trackingManager.state == .idle },
            set: { _ in }
        )) {
            if let info = updateManager.updateInfo {
                AppUpdateView(updateInfo: info) {
                    updateManager.dismissUpdate(version: info.latestVersionName)
                }
            }
        }
        // C2 — brand system v1: Inter as the app-wide default family, cyan as the
        // framework tint (selected tab, switches, framework controls). Individual
        // views still override per role.
        .brandDefaultFont()
        .tint(BrandColor.primary)
        // TASK-288: runs on every OS version. See View.ageSignalCheck() for why that matters.
        .ageSignalCheck()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// SwiftUI's TabView does not publish a selection change when the active item is tapped again.
/// Observe the UIKit tab bar only for that reselect gesture; ordinary content taps are untouched.
///
/// TASK-226 added the tapped item's position. It is derived from the tap's x coordinate rather than
/// from `tabBar.selectedItem`, because on a tab *switch* the selection changes around this gesture
/// and reading it here would race; a position does not.
private struct TabBarReselectObserver: UIViewRepresentable {
    let onReselect: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onReselect: onReselect) }
    func makeUIView(context: Context) -> UIView { UIView(frame: .zero) }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.onReselect = onReselect
        DispatchQueue.main.async {
            guard let tabBar = Self.findTabBar(from: view), context.coordinator.tabBar !== tabBar else { return }
            if let oldTabBar = context.coordinator.tabBar, let gesture = context.coordinator.gesture {
                oldTabBar.removeGestureRecognizer(gesture)
            }
            let gesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tabBarTapped(_:)))
            gesture.cancelsTouchesInView = false
            tabBar.addGestureRecognizer(gesture)
            context.coordinator.tabBar = tabBar
            context.coordinator.gesture = gesture
        }
    }

    private static func findTabBar(from view: UIView) -> UITabBar? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UITabBarController { return controller.tabBar }
            responder = next
        }
        if let rootView = view.window?.rootViewController?.view {
            return findTabBar(in: rootView)
        }
        return nil
    }

    private static func findTabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar { return tabBar }
        for child in view.subviews {
            if let tabBar = findTabBar(in: child) { return tabBar }
        }
        return nil
    }

    final class Coordinator: NSObject {
        var onReselect: (Int) -> Void
        weak var tabBar: UITabBar?
        weak var gesture: UITapGestureRecognizer?

        init(onReselect: @escaping (Int) -> Void) { self.onReselect = onReselect }

        @objc func tabBarTapped(_ gesture: UITapGestureRecognizer) {
            guard let tabBar else { return }
            let point = gesture.location(in: tabBar)
            guard tabBar.bounds.contains(point), tabBar.selectedItem != nil else { return }
            let count = tabBar.items?.count ?? 0
            guard count > 0, tabBar.bounds.width > 0 else { return }
            let itemWidth = tabBar.bounds.width / CGFloat(count)
            let index = min(count - 1, max(0, Int(point.x / itemWidth)))
            onReselect(index)
        }
    }
}

#Preview {
    ContentView()
}
