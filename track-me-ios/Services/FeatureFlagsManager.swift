import CoreFoundation
import Foundation
import FirebaseFirestore

/// TASK-418 / SCOPE_1.9.6 §3 & §10.2 — strict allowlist of Firestore `config/feature_flags`
/// boolean switches.
///
/// Every flag defaults fail-closed to `false` until its gate passes; each On slice flips its own
/// `bakedInDefault` only at release readiness while remote `false` always overrides it.
nonisolated enum FeatureFlag: String, CaseIterable, Sendable {
    // §3 Switch-gated slices
    case rxJoinRides = "rx_join_rides"
    case rxLiveIdleCadence = "rx_live_idle_cadence"
    case rxPathMatching = "rx_path_matching"
    case rxFastestSplits = "rx_fastest_splits"
    case rxWalkDeparture = "rx_walk_departure"
    case rxPhotoStickers = "rx_photo_stickers"

    // §10.2 On-slice kill switches (slip rule)
    case rxRideInspection = "rx_ride_inspection"
    case rxShareStudio = "rx_share_studio"
    case rxAchievements = "rx_achievements"
    case rxProgressTrail = "rx_progress_trail"
    case rxRouteMarkers = "rx_route_markers"
    case rxHiddenMapWork = "rx_hidden_map_work"
    case rxLiveControlsV2 = "rx_live_controls_v2"
    /// SCOPE_1.9.8 §14 (TASK-468): Live share and Groups as one feature. Read through
    /// `LiveRideAvailability`, which keeps it off on iOS until iOS's Live ride screens are in.
    case rxLiveRide = "rx_live_ride"

    // 1.9.8 (SCOPE_1.9.8 §6): off hides the 2026 | 2027 toggle and shows Classic to everyone.
    case rxHomeWorld = "rx_home_world"
    // 1.9.8 (SCOPE_1.9.8 §13): recap videos. On for everyone once QA passes; no A/B.
    case rxRecap = "rx_recap"

    var key: String { rawValue }

    var bakedInDefault: Bool { false }
}

/// Reads `config/feature_flags` independently of telemetry delivery and user telemetry consent.
///
/// **Storage invariant:** persists cached overrides in the dedicated suite `suiteName` — NEVER in
/// `UserDefaults.standard`, so nothing here can affect `OnboardingGate.resolveAtLaunch()`.
nonisolated final class FeatureFlagsManager: @unchecked Sendable {
    static let defaultSuiteName = "in.shvms.trackme.feature_flags"
    static let configCollection = "config"
    static let flagsDocument = "feature_flags"
    private static let lastSyncKey = "_last_remote_sync_millis"

    static let shared = FeatureFlagsManager()

    /// Posted after the resolved flags change. TASK-422 Slice 2b recomputes awards when a switch moves.
    static let didChangeNotification = Notification.Name("in.shvms.trackme.featureFlagsDidChange")

    private let defaults: UserDefaults?
    private let clockMillis: () -> Int64
    private let lock = NSLock()
    private var currentFlags: [FeatureFlag: Bool]
    private var listenerRegistration: ListenerRegistration?

    init(
        defaults: UserDefaults? = UserDefaults(suiteName: FeatureFlagsManager.defaultSuiteName),
        clockMillis: @escaping () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1_000.0).rounded()) }
    ) {
        self.defaults = defaults
        self.clockMillis = clockMillis
        self.currentFlags = Self.loadCachedFlags(from: defaults)
    }

    // Xcode 26's simulator runtime can synthesize a main-actor-isolated destructor and abort while
    // tearing down under XCTest (same workaround as ModelContainerDiagnostics).
    nonisolated deinit {}

    func isEnabled(_ flag: FeatureFlag) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return currentFlags[flag] ?? flag.bakedInDefault
    }

    func lastRemoteSyncEpochMillis() -> Int64? {
        guard let defaults, defaults.object(forKey: Self.lastSyncKey) != nil else { return nil }
        let value = Int64(defaults.double(forKey: Self.lastSyncKey))
        return value > 0 ? value : nil
    }

    /// Attaches a non-blocking snapshot listener to `config/feature_flags`.
    /// Call strictly **after** `OnboardingGate.resolveAtLaunch()` and `configureFirebase()`.
    func startRemoteSync(firestore: Firestore? = nil) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        lock.lock()
        let alreadyListening = listenerRegistration != nil
        lock.unlock()
        guard !alreadyListening else { return }

        let db = firestore ?? Firestore.firestore()
        let registration = db
            .collection(Self.configCollection)
            .document(Self.flagsDocument)
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                guard let self else { return }
                if let error {
                    NSLog("FeatureFlagsManager: listen failed; retaining cached values: %@", error.localizedDescription)
                    return
                }
                guard let snapshot else {
                    NSLog("FeatureFlagsManager: snapshot was nil; retaining cached values")
                    return
                }
                self.handleSnapshot(
                    exists: snapshot.exists,
                    isFromCache: snapshot.metadata.isFromCache,
                    data: snapshot.data()
                )
            }

        lock.lock()
        listenerRegistration = registration
        lock.unlock()
    }

    func stopRemoteSync() {
        lock.lock()
        let reg = listenerRegistration
        listenerRegistration = nil
        lock.unlock()
        reg?.remove()
    }

    func handleSnapshot(exists: Bool, isFromCache: Bool, data: [String: Any]?) {
        if exists {
            applyRemoteDocument(data, recordSyncTimestamp: !isFromCache)
        } else if !isFromCache {
            clearRemoteOverrides()
        } else {
            NSLog("FeatureFlagsManager: ignoring cache-only missing snapshot; retaining persisted overrides")
        }
    }

    func applyRemoteDocument(_ raw: [String: Any]?, recordSyncTimestamp: Bool = true) {
        let resolved = Self.parsePayload(raw)
        if let defaults {
            for flag in FeatureFlag.allCases {
                if let exactBool = Self.extractExactBool(raw?[flag.key]) {
                    defaults.set(exactBool, forKey: flag.key)
                } else {
                    defaults.removeObject(forKey: flag.key)
                }
            }
            if recordSyncTimestamp {
                defaults.set(Double(clockMillis()), forKey: Self.lastSyncKey)
            }
        }
        setCurrentFlags(resolved)
    }

    func clearRemoteOverrides() {
        if let defaults {
            for flag in FeatureFlag.allCases {
                defaults.removeObject(forKey: flag.key)
            }
            defaults.set(Double(clockMillis()), forKey: Self.lastSyncKey)
        }
        setCurrentFlags(Self.defaultFlagMap())
    }

    private func setCurrentFlags(_ next: [FeatureFlag: Bool]) {
        lock.lock()
        let joinsChanged = currentFlags[.rxJoinRides] != next[.rxJoinRides]
        let changed = currentFlags != next
        currentFlags = next
        lock.unlock()
        if changed { NotificationCenter.default.post(name: Self.didChangeNotification, object: self) }
        if joinsChanged {
            Task { @MainActor in
                NotificationCenter.default.post(name: .rideJoinsChanged, object: nil)
                HomeDashboardRepository.shared.invalidate()
            }
        }
    }

    static func defaultFlagMap() -> [FeatureFlag: Bool] {
        Dictionary(uniqueKeysWithValues: FeatureFlag.allCases.map { ($0, $0.bakedInDefault) })
    }

    /// Strict boolean extraction: rejects `NSNumber` integers (0/1), strings ("true"), arrays,
    /// and dictionaries so only real JSON/Firestore booleans can flip a release switch.
    static func extractExactBool(_ value: Any?) -> Bool? {
        guard let value else { return nil }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else {
            return nil
        }
        return number.boolValue
    }

    static func parsePayload(_ raw: [String: Any]?) -> [FeatureFlag: Bool] {
        Dictionary(uniqueKeysWithValues: FeatureFlag.allCases.map { flag in
            (flag, extractExactBool(raw?[flag.key]) ?? flag.bakedInDefault)
        })
    }

    private static func loadCachedFlags(from defaults: UserDefaults?) -> [FeatureFlag: Bool] {
        Dictionary(uniqueKeysWithValues: FeatureFlag.allCases.map { flag in
            guard let defaults, defaults.object(forKey: flag.key) != nil else {
                return (flag, flag.bakedInDefault)
            }
            return (flag, extractExactBool(defaults.object(forKey: flag.key)) ?? flag.bakedInDefault)
        })
    }
}
