import Foundation

/// TASK-425 (G8) — versioned one-time migration splitting legacy `autoTripChainingEnabled`
/// into separate `autoCompleteRideEnabled` and `standbyAutoStartEnabled` keys.
///
/// Invariant: Execute **strictly after** `OnboardingGate.resolveAtLaunch()` so writing
/// migration keys never flips `hasExistingPreferences` on a brand-new install.
nonisolated enum HandsFreePreferencesMigration {
    static let migrationVersionKey = "handsFreePrefsMigrationVersion"
    static let currentVersion = 1

    static let legacyAutoTripChainingKey = "autoTripChainingEnabled"
    static let autoCompleteEnabledKey = "autoCompleteRideEnabled"
    static let standbyAutoStartEnabledKey = "standbyAutoStartEnabled"
    static let autoEndDwellMinutesKey = "autoEndDwellMinutes"
    static let autoEndCropDwellEnabledKey = "autoEndCropDwellEnabled"

    static let defaultUnsetDwellMinutes = 30
    static let legacyOptedInDwellMinutes = 10

    struct Result: Equatable, Sendable {
        let autoCompleteEnabled: Bool
        let standbyAutoStartEnabled: Bool
        let autoEndDwellMinutes: Int
        let autoEndCropDwellEnabled: Bool
        let didMigrate: Bool
    }

    @discardableResult
    static func migrateIfNeeded(defaults: UserDefaults = .standard) -> Result {
        let version = defaults.integer(forKey: migrationVersionKey)
        let hasExplicitDwell = defaults.object(forKey: autoEndDwellMinutesKey) != nil
        let hasExplicitCrop = defaults.object(forKey: autoEndCropDwellEnabledKey) != nil

        if version >= currentVersion {
            let autoComplete = defaults.object(forKey: autoCompleteEnabledKey) as? Bool
                ?? defaults.bool(forKey: legacyAutoTripChainingKey)
            let standby = defaults.object(forKey: standbyAutoStartEnabledKey) as? Bool
                ?? defaults.bool(forKey: legacyAutoTripChainingKey)
            let dwell: Int
            if hasExplicitDwell {
                dwell = min(max(defaults.integer(forKey: autoEndDwellMinutesKey), 1), 60)
            } else {
                dwell = autoComplete ? legacyOptedInDwellMinutes : defaultUnsetDwellMinutes
            }
            let crop = hasExplicitCrop ? defaults.bool(forKey: autoEndCropDwellEnabledKey) : true
            return Result(
                autoCompleteEnabled: autoComplete,
                standbyAutoStartEnabled: standby,
                autoEndDwellMinutes: dwell,
                autoEndCropDwellEnabled: crop,
                didMigrate: false
            )
        }

        let hasLegacyKey = defaults.object(forKey: legacyAutoTripChainingKey) != nil
        let optedIn = hasLegacyKey && defaults.bool(forKey: legacyAutoTripChainingKey)
        let dwell: Int
        if hasExplicitDwell {
            dwell = min(max(defaults.integer(forKey: autoEndDwellMinutesKey), 1), 60)
        } else {
            dwell = optedIn ? legacyOptedInDwellMinutes : defaultUnsetDwellMinutes
        }
        let crop = hasExplicitCrop ? defaults.bool(forKey: autoEndCropDwellEnabledKey) : true

        defaults.set(optedIn, forKey: autoCompleteEnabledKey)
        defaults.set(optedIn, forKey: standbyAutoStartEnabledKey)
        defaults.set(dwell, forKey: autoEndDwellMinutesKey)
        defaults.set(crop, forKey: autoEndCropDwellEnabledKey)
        defaults.set(currentVersion, forKey: migrationVersionKey)

        return Result(
            autoCompleteEnabled: optedIn,
            standbyAutoStartEnabled: optedIn,
            autoEndDwellMinutes: dwell,
            autoEndCropDwellEnabled: crop,
            didMigrate: true
        )
    }

    /// Single writer keeping legacy + split auto-complete/standby keys strictly in sync.
    static func setHandsFreeEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: legacyAutoTripChainingKey)
        defaults.set(enabled, forKey: autoCompleteEnabledKey)
        defaults.set(enabled, forKey: standbyAutoStartEnabledKey)
    }
}
