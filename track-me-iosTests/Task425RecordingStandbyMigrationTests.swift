import CoreLocation
import XCTest
@testable import track_me_ios

@MainActor
final class Task425RecordingStandbyMigrationTests: XCTestCase {

    private func freshDefaults(_ suite: String) -> UserDefaults {
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    func testMigrationMatrixCoversCleanUpgradeOffOnCustomAndIdempotency() {
        // 1. Clean first install -> both off, 30 min, crop on
        let cleanD = freshDefaults("task425.clean")
        let clean = HandsFreePreferencesMigration.migrateIfNeeded(defaults: cleanD)
        XCTAssertTrue(clean.didMigrate)
        XCTAssertFalse(clean.autoCompleteEnabled)
        XCTAssertFalse(clean.standbyAutoStartEnabled)
        XCTAssertEqual(clean.autoEndDwellMinutes, 30)
        XCTAssertTrue(clean.autoEndCropDwellEnabled)
        XCTAssertEqual(cleanD.integer(forKey: HandsFreePreferencesMigration.migrationVersionKey), 1)

        // 2. Populated 1.9.5 upgrade without hands-free key -> both off, 30 min
        let upgD = freshDefaults("task425.upgrade")
        upgD.set(true, forKey: "telemetryEnabled")
        let upg = HandsFreePreferencesMigration.migrateIfNeeded(defaults: upgD)
        XCTAssertFalse(upg.autoCompleteEnabled)
        XCTAssertFalse(upg.standbyAutoStartEnabled)
        XCTAssertEqual(upg.autoEndDwellMinutes, 30)

        // 3. Explicit off -> both off, 30 min
        let offD = freshDefaults("task425.off")
        offD.set(false, forKey: HandsFreePreferencesMigration.legacyAutoTripChainingKey)
        let off = HandsFreePreferencesMigration.migrateIfNeeded(defaults: offD)
        XCTAssertFalse(off.autoCompleteEnabled)
        XCTAssertFalse(off.standbyAutoStartEnabled)
        XCTAssertEqual(off.autoEndDwellMinutes, 30)

        // 4. Explicit on with unset dwell -> both on, RETAINS 10 min
        let onD = freshDefaults("task425.on")
        onD.set(true, forKey: HandsFreePreferencesMigration.legacyAutoTripChainingKey)
        let on = HandsFreePreferencesMigration.migrateIfNeeded(defaults: onD)
        XCTAssertTrue(on.autoCompleteEnabled)
        XCTAssertTrue(on.standbyAutoStartEnabled)
        XCTAssertEqual(on.autoEndDwellMinutes, 10)
        XCTAssertTrue(on.autoEndCropDwellEnabled)

        // 5. Explicit custom interval & crop=false preserved
        let customD = freshDefaults("task425.custom")
        customD.set(true, forKey: HandsFreePreferencesMigration.legacyAutoTripChainingKey)
        customD.set(15, forKey: HandsFreePreferencesMigration.autoEndDwellMinutesKey)
        customD.set(false, forKey: HandsFreePreferencesMigration.autoEndCropDwellEnabledKey)
        let custom = HandsFreePreferencesMigration.migrateIfNeeded(defaults: customD)
        XCTAssertTrue(custom.autoCompleteEnabled)
        XCTAssertEqual(custom.autoEndDwellMinutes, 15)
        XCTAssertFalse(custom.autoEndCropDwellEnabled)

        // 6. Rerun is a strict no-op keeping split preference intact
        customD.set(false, forKey: HandsFreePreferencesMigration.standbyAutoStartEnabledKey)
        let rerun = HandsFreePreferencesMigration.migrateIfNeeded(defaults: customD)
        XCTAssertFalse(rerun.didMigrate)
        XCTAssertTrue(rerun.autoCompleteEnabled)
        XCTAssertFalse(rerun.standbyAutoStartEnabled)
        XCTAssertEqual(rerun.autoEndDwellMinutes, 15)
        XCTAssertFalse(rerun.autoEndCropDwellEnabled)
    }

    func testHiddenMapZeroRebuildsAndThermalThrottle() {
        let gate = VisibleMapGeometryGate<Int>()
        let trace = Array(0..<5_000)

        XCTAssertTrue(gate.update(source: trace, isMapVisible: false, thermalLevel: .nominal, nowSeconds: 0).isEmpty)
        XCTAssertTrue(gate.update(source: trace, isMapVisible: false, thermalLevel: .severe, nowSeconds: 1).isEmpty)
        XCTAssertEqual(gate.rebuildCount, 0)
        XCTAssertEqual(gate.hiddenSkipCount, 2)

        let returned = gate.update(source: trace, isMapVisible: true, thermalLevel: .severe, nowSeconds: 2, forceReturnFrame: true)
        XCTAssertEqual(gate.rebuildCount, 1)
        XCTAssertEqual(returned.first, 0)
        XCTAssertEqual(returned.last, 4_999)
        XCTAssertLessThanOrEqual(returned.count, 400)

        let throttled = gate.update(source: trace + [5_000], isMapVisible: true, thermalLevel: .severe, nowSeconds: 3)
        XCTAssertEqual(gate.rebuildCount, 1)
        XCTAssertEqual(throttled, returned)
        XCTAssertFalse(MapPresentationPolicy.budget(isMapVisible: true, thermalLevel: .severe).allowHeavyAnimations)
        XCTAssertTrue(MapPresentationPolicy.budget(isMapVisible: true, thermalLevel: .nominal).allowHeavyAnimations)
        XCTAssertEqual(MapPresentationPolicy.budget(isMapVisible: true, thermalLevel: .nominal).maxPolylinePoints, .max)
        XCTAssertEqual(gate.update(source: trace, isMapVisible: true, thermalLevel: .nominal, nowSeconds: 6, forceReturnFrame: true).count, 5_000)
    }

    func testMigratedCleanInstallCanEnableHandsFreeAndAutoEndRide() {
        let d = freshDefaults("task425.migrate_then_enable")
        let migrated = HandsFreePreferencesMigration.migrateIfNeeded(defaults: d)
        XCTAssertFalse(migrated.autoCompleteEnabled)
        XCTAssertFalse(migrated.standbyAutoStartEnabled)

        // Enable via the shared single setter (syncs all 3 keys)
        HandsFreePreferencesMigration.setHandsFreeEnabled(true, defaults: d)
        XCTAssertTrue(d.bool(forKey: HandsFreePreferencesMigration.legacyAutoTripChainingKey))
        XCTAssertTrue(d.bool(forKey: HandsFreePreferencesMigration.autoCompleteEnabledKey))
        XCTAssertTrue(d.bool(forKey: HandsFreePreferencesMigration.standbyAutoStartEnabledKey))

        let detector = DwellDetector(isAutoTripChainingEnabled: d.bool(forKey: HandsFreePreferencesMigration.legacyAutoTripChainingKey))
        detector.autoCompleteEnabledOverride = d.bool(forKey: HandsFreePreferencesMigration.autoCompleteEnabledKey)
        detector.standbyAutoStartEnabledOverride = d.bool(forKey: HandsFreePreferencesMigration.standbyAutoStartEnabledKey)
        detector.autoEndDwellMinutes = d.integer(forKey: HandsFreePreferencesMigration.autoEndDwellMinutesKey)

        let coord = CLLocationCoordinate2D(latitude: 12.9000, longitude: 77.6000)
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(detector.evaluate(coordinate: coord, speedKmh: 0, now: base, horizontalAccuracy: 5).state, .activeTracking)
        XCTAssertEqual(detector.evaluate(coordinate: coord, speedKmh: 0, now: base.addingTimeInterval(60), horizontalAccuracy: 5).state, .dwelling)
        XCTAssertTrue(detector.evaluate(coordinate: coord, speedKmh: 0, now: base.addingTimeInterval(31 * 60), horizontalAccuracy: 5).shouldAutoEndRide)
    }

    func testWalkDepartureDisabledUsesShippedGateAndEnabledActivatesForWalkers() {
        let anchor = CLLocationCoordinate2D(latitude: 12.9000, longitude: 77.6000)
        let sixtyMetersNorth = CLLocationCoordinate2D(latitude: 12.9000 + (60.0 / 111_195.0), longitude: 77.6000)
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        let off = DwellDetector(isAutoTripChainingEnabled: true)
        off.isWalkDepartureEnabled = false
        off.isFootPersona = true
        off.transitionToStandby(lastAnchorCoordinate: anchor, now: base)
        XCTAssertFalse(off.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(1), horizontalAccuracy: 5).shouldAutoStartNextRide)
        XCTAssertFalse(off.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(30), horizontalAccuracy: 5).shouldAutoStartNextRide)

        let on = DwellDetector(isAutoTripChainingEnabled: true)
        on.isWalkDepartureEnabled = true
        on.isFootPersona = true
        on.transitionToStandby(lastAnchorCoordinate: anchor, now: base)
        XCTAssertFalse(on.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(1), horizontalAccuracy: 5).shouldAutoStartNextRide)
        XCTAssertTrue(on.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(17), horizontalAccuracy: 5).shouldAutoStartNextRide)

        let jitter = DwellDetector(isAutoTripChainingEnabled: true)
        jitter.isWalkDepartureEnabled = true
        jitter.isFootPersona = true
        jitter.transitionToStandby(lastAnchorCoordinate: anchor, now: base)
        XCTAssertFalse(jitter.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(1), horizontalAccuracy: 50).shouldAutoStartNextRide)
        XCTAssertFalse(jitter.evaluate(coordinate: sixtyMetersNorth, speedKmh: 5.0, now: base.addingTimeInterval(25), horizontalAccuracy: 50).shouldAutoStartNextRide)
    }
}
