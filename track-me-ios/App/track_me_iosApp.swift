//
//  track_me_iosApp.swift
//  track-me-ios
//
//  Created by Shivam Singh on 22/06/26.
//

import SwiftUI
import SwiftData
import FirebaseCore
import FirebaseFirestore
import FirebaseMessaging
import FirebaseAuth
import GoogleSignIn
import UserNotifications

private enum AppLaunchEnvironment {
    static let isUnitTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    static func configureFirebase() {
        guard isUnitTesting else {
            FirebaseApp.configure()
            return
        }

        // Hosted unit tests launch the application target, but clean checkouts intentionally do
        // not contain the gitignored GoogleService-Info.plist. A syntactically valid, non-secret
        // configuration keeps FirebaseAuth available to views without contacting a real project.
        let options = FirebaseOptions(
            googleAppID: "1:000000000000:ios:0000000000000000",
            gcmSenderID: "000000000000"
        )
        options.apiKey = String(repeating: "A", count: 39)
        options.projectID = "track-me-unit-tests"
        FirebaseApp.configure(options: options)
    }
}

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, MessagingDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        // This must be the first launch action. Cleanup and SDK initialization below can write
        // defaults, which would make a fresh install indistinguishable from an upgrade.
        // (Reading the version it is about to overwrite writes nothing.)
        let previousVersion = UserDefaults.standard.string(forKey: OnboardingGate.lastVersionKey)
        let onboarding = OnboardingGate.resolveAtLaunch()
        // TASK-461 (SCOPE_1.9.8 §6): new install or existing user, told now or never.
        HomeViewStore().recordCohortIfNeeded(
            onboarding: onboarding,
            previousVersion: previousVersion,
            currentVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        )
        // TASK-425 (G8): versioned one-time split strictly AFTER OnboardingGate.resolveAtLaunch().
        HandsFreePreferencesMigration.migrateIfNeeded()
        AppLaunchEnvironment.configureFirebase()
        if FirestoreLaunchPersistencePolicy.shouldUseMemoryOnlyCache(
            isProtectedDataAvailable: application.isProtectedDataAvailable,
            isUsingInMemorySwiftDataFallback: ModelContainerDiagnostics.shared.isUsingInMemoryFallback,
            isUnitTesting: AppLaunchEnvironment.isUnitTesting
        ) {
            let db = Firestore.firestore()
            let settings = db.settings
            settings.cacheSettings = MemoryCacheSettings()
            db.settings = settings
        }
        if !AppLaunchEnvironment.isUnitTesting {
            CrashlyticsErrorLogger.shared.initialize()
            // The store is opened before Firebase exists, so a failure there cannot report itself.
            // If it fell back to memory, the rider is looking at an app with no history: say so
            // out loud rather than letting it read as "you have never ridden anywhere".
            if let failure = ModelContainerDiagnostics.shared.takeFailure() {
                CrashlyticsErrorLogger.shared.log("ModelContainer fell back to in-memory storage")
                CrashlyticsErrorLogger.shared.recordError(failure)
            }
            _ = Auth.auth().addStateDidChangeListener { _, user in
                CrashlyticsErrorLogger.shared.setUserId(user?.uid)
            }
            TrustedWatchersManager.shared.bindToAuth()
            // TASK-418: read config/feature_flags strictly after OnboardingGate.resolveAtLaunch()
            // and independently of telemetry delivery / consent.
            FeatureFlagsManager.shared.startRemoteSync()
            TelemetryManager.shared.initializePostHog(deferRemoteConfig: !application.isProtectedDataAvailable)
        }
        UNUserNotificationCenter.current().delegate = self
        Messaging.messaging().delegate = self
        GroupStatusAlertCoordinator.shared.registerNotificationCategory(
            additionalCategories: [
                WeeklyRecapScheduler.returnNotificationCategory,
                ForgottenRideNotifier.notificationCategory,
            ]
        )
        if !AppLaunchEnvironment.isUnitTesting {
            // SCOPE_1.8.7 §6.3. Registering for remote notifications does not prompt — the prompt
            // is `requestAuthorization`, which this deliberately does not call. TASK-284's rule is
            // that a permission request has to arrive at a moment that earns it, and app launch is
            // not that moment.
            application.registerForRemoteNotifications()
            // Follows the authorization the user has already given, in both directions. This is
            // also the only thing that recovers a subscription after a reinstall, a restore, or the
            // user turning notifications back on in Settings without opening anything of ours.
            BroadcastSubscription.sync()
        }
        // The age-range request is started from ContentView, where SwiftUI supplies the
        // presentation-bound requestAgeRange action required by DeclaredAgeRange.
        return true
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        TelemetryManager.shared.startRemoteConfigListener()
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Messaging.messaging().apnsToken = deviceToken
        BroadcastSubscription.sync()
    }

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        BroadcastSubscription.sync()
        TrustedWatchersManager.shared.syncFcmToken(fcmToken)
    }

    /// SCOPE_1.8.7 §6.3 — a data-only operator broadcast.
    ///
    /// Data-only means iOS shows nothing by itself: this is where the payload is validated and,
    /// only if it survives, turned into a local notification. An `alert` payload would have been
    /// rendered before any of our code ran.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            if let type = userInfo["type"] as? String,
               (type == "live_share_started" || type == "live_share_ended") {
                _ = await TrustedWatchersManager.shared.refreshInbox()
                completionHandler(.newData)
                return
            }
            let stored = OperatorBroadcastReceiver.handle(userInfo)
            // Reporting .newData for a duplicate or a refused payload teaches iOS to throttle
            // background deliveries — including the ones the user does need.
            completionHandler(stored ? .newData : .noData)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            let userInfo = response.notification.request.content.userInfo
            if let type = userInfo["type"] as? String,
               (type == "live_share_started" || type == "live_share_ended"),
               let sessionId = userInfo["sessionId"] as? String {
                TrustedWatchersManager.shared.openLiveSessionFromNotification(
                    sessionId: sessionId,
                    shareUrl: userInfo["shareUrl"] as? String
                )
                completionHandler()
                return
            }

            switch response.actionIdentifier {
            // §6.1.1 #4 / TASK-372. "Finish ride" goes through the ordinary stop path — cropping
            // trailing stationary points when Hands-Free Auto-Stop is off so forgotten indoor rides
            // do not save hours of zero-speed duration.
            case ForgottenRideNotifier.finishActionIdentifier:
                TrackingManager.shared.finishForgottenRideFromNotification()
            // "Keep recording" only dismisses. The once-per-ride flag was set when the question was
            // asked, so there is no state to change: answering "yes I am still here" and answering
            // nothing must lead to the same place.
            case ForgottenRideNotifier.keepActionIdentifier:
                break
            case WeeklyRecapScheduler.stopReturnActionIdentifier:
                if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
                    UIApplication.shared.open(settings, options: [:], completionHandler: nil)
                }
            case GroupStatusAlertCoordinator.muteActionIdentifier:
                GroupRideManager.shared.setAlertsMuted(true)
            case GroupStatusAlertCoordinator.viewActionIdentifier, UNNotificationDefaultActionIdentifier:
                if response.notification.request.identifier.hasPrefix(GroupStatusAlertCoordinator.notificationPrefix) {
                    GroupRideManager.shared.requestCommunityNavigation()
                } else if response.notification.request.identifier == WeeklyRecapScheduler.identifier {
                    WeeklyRecapCoordinator.shared.markOpenedFromNotification()
                    await WeeklyRecapCoordinator.shared.check()
                } else if response.notification.request.identifier == RecapReminderScheduler.identifier {
                    RecapOpenRequest.shared.openFromNotification(userInfo)
                } else if response.notification.request.identifier == WeeklyRecapScheduler.firstTripIdentifier {
                    TelemetryManager.shared.trackFirstTripNudgeOpened()
                    await WeeklyRecapScheduler.refresh()
                }
            default:
                break
            }
            completionHandler()
        }
    }
}

@main
struct track_me_iosApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    
    /// The ride store. Built by a factory that never traps — see `ModelContainerFactory` for why
    /// that matters more from 1.8.7 onwards than it did before.
    var sharedModelContainer: ModelContainer = ModelContainerFactory.make()
    
    @AppStorage("appTheme") private var appTheme: String = "system"
    @AppStorage("appLanguage") private var appLanguage: String = "en"
    
    var colorScheme: ColorScheme? {
        switch appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if ModelContainerDiagnostics.shared.isUsingInMemoryFallback {
                    PersistentStoreUnavailableView()
                } else {
                    ContentView()
                        .onOpenURL { url in
                            if GIDSignIn.sharedInstance.handle(url) { return }
                            if Auth.auth().canHandle(url) { return }
                            // TASK-468: a Live ride invitation first, only while Live ride is on.
                            if LiveRideJoinRequest.shared.handle(url) { return }
                            if handleLiveShareDeepLink(url) { return }
                            _ = GroupRideManager.shared.handleIncomingURL(url)
                        }
                        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
                            guard let url = userActivity.webpageURL else { return }
                            if LiveRideJoinRequest.shared.handle(url) { return }
                            if handleLiveShareDeepLink(url) { return }
                            _ = GroupRideManager.shared.handleIncomingURL(url)
                        }
                        .onAppear {
                            DataRepository.shared.setup(container: sharedModelContainer)
                            HomeDashboardRepository.shared.configure(container: sharedModelContainer)
                            let state = OnboardingState(
                                rawValue: UserDefaults.standard.string(forKey: OnboardingGate.stateKey) ?? ""
                            ) ?? .legacy
                            try? OnboardingSampleRideSeeder.seedIfNeeded(
                                context: sharedModelContainer.mainContext,
                                onboardingState: state,
                                title: LocalizationHelper.localized("Sample ride")
                            )
                            #if DEBUG
                            // TASK-441: `-qaImportFixtures` / `-qaDeleteFixtures` launch arguments.
                            if !AppLaunchEnvironment.isUnitTesting {
                                QaFixtureImporter.runLaunchArguments(context: sharedModelContainer.mainContext)
                            }
                            #endif
                            // TASK-422 Slice 2b: silent award recompute once the store is open, and
                            // again whenever a switch changes.
                            if !AppLaunchEnvironment.isUnitTesting { AchievementSyncHost.start() }
                            Task {
                                await RideRecoveryManager.runLaunchRecovery(container: sharedModelContainer)
                                // TASK-468 item 2: the live share comes back with its ride, and
                                // the group with it: a group this phone hosts for a share that did
                                // not come back is dropped. Unconfirmed stops are sent again.
                                let liveShare = LiveSharingManager.shared
                                liveShare.restoreAfterLaunch(
                                    rideResumed: TrackingManager.shared.currentRideId != nil)
                                GroupRideManager.shared.restore(
                                    activeLiveSessionId: liveShare.isActive ? liveShare.sessionId : nil)
                                // TASK-443: finish deletes the app was killed in the middle of.
                                RideRemoval.purgeQuietly(container: sharedModelContainer)
                                await HomeDashboardRepository.shared.prepare()
                                // Dismiss any Live Activity left over from a crash/force-quit.
                                RideActivityManager.shared.endOrphanedActivities(
                                    activeRideId: TrackingManager.shared.currentRideId?.uuidString
                                )
                                FirestoreSyncManager.shared.syncOnForegroundIfDue()
                                // Push is the fast path, not the only one. Reconcile the durable
                                // broadcast record for anyone APNs did not reach.
                                await BroadcastReconciler.reconcile()
                                // Settle any fired return notice, re-arm from the exact last
                                // activity, then schedule the eligible recap inside the shared
                                // Class C budget.
                                await WeeklyRecapScheduler.refresh()
                                _ = await AppUpdateManager.shared.checkForUpdate()
                            }
                        }
                        .withGlobalToasts()
                }
            }
            .preferredColorScheme(colorScheme)
            .environment(\.locale, Locale(identifier: appLanguage))
        }
        .modelContainer(sharedModelContainer)
    }

    private func handleLiveShareDeepLink(_ url: URL) -> Bool {
        switch LiveShareLink.parse(url: url) {
        case .watcherInvite(let invite):
            TrustedWatchersManager.shared.setPendingWatcherInvite(invite)
            return true
        case .session(let sessionId):
            TrustedWatchersManager.shared.openLiveSession(sessionId: sessionId, trackPush: false)
            return true
        case nil:
            return false
        }
    }
}
