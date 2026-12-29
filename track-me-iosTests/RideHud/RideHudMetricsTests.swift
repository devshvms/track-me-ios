import XCTest
@testable import track_me_ios

/// TASK-469 (iOS): the ride screen's figures, map status pills, control lock guard, and 7-language
/// catalog coverage (SCOPE_1.9.8 §15). Cases follow Android's `ActiveRideHudPanelTest` (#89) where
/// the two platforms share the contract.
@MainActor
final class RideHudMetricsTests: XCTestCase {
    func testWalkAndRunShowPaceAndEverythingElseShowsSpeed() {
        XCTAssertTrue(RideHudMetrics.usesPace(.walk))
        XCTAssertTrue(RideHudMetrics.usesPace(.run), "§15: Run shows pace too (today's iOS screen shows speed)")
        for persona in [RidePersona.cycling, .bikeDrive, .carDrive, .auto] {
            XCTAssertFalse(RideHudMetrics.usesPace(persona), "\(persona)")
        }
    }

    func testAWalkShowsPaceAndItsAverageNeverSpeed() {
        // 2.5 km in 25:00 with 6.0 km/h now: 10:00 /km now, 10:00 /km average.
        let line = RideHudMetrics.line(persona: .walk, currentSpeedMps: 6.0 / 3.6, distanceMeters: 2_500,
                                       durationSeconds: 25 * 60, unit: .metric)
        XCTAssertEqual(line.kind, .pace)
        XCTAssertEqual(line.current, "10:00")
        XCTAssertEqual(line.average, "10:00")
        XCTAssertEqual(line.unit, "/km")
        XCTAssertEqual(line.averageAccessibility, "10:00 /km")
        XCTAssertFalse([line.current, line.average, line.unit].contains { $0.contains("km/h") }, "never both")
    }

    func testARideShowsSpeedAndItsAverage() {
        // As Android's test: 24.5 km/h now, 21.3 km/h average.
        let line = RideHudMetrics.line(persona: .cycling, currentSpeedMps: 24.5 / 3.6, distanceMeters: 21_300,
                                       durationSeconds: 3_600, unit: .metric)
        XCTAssertEqual(line.kind, .speed)
        XCTAssertEqual(line.current, String(format: "%.1f", locale: Locale.current, 24.5))
        XCTAssertEqual(line.average, String(format: "%.1f", locale: Locale.current, 21.3))
        XCTAssertEqual(line.unit, "km/h")
        XCTAssertFalse(line.unit.hasPrefix("/"), "never pace")
    }

    func testPaceFollowsTheRidersUnit() {
        let line = RideHudMetrics.line(persona: .run, currentSpeedMps: 1609.344 / 480, distanceMeters: 1609.344,
                                       durationSeconds: 480, unit: .imperial)
        XCTAssertEqual(line.current, "8:00")
        XCTAssertEqual(line.average, "8:00")
        XCTAssertEqual(line.unit, "/mi")
        XCTAssertEqual(RideHudMetrics.line(persona: .carDrive, currentSpeedMps: 0, distanceMeters: 0,
                                           durationSeconds: 0, unit: .imperial).unit, "mph")
    }

    func testBeforeTheRideHasDistanceTheAverageIsEmptyNotMadeUp() {
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 0, durationSeconds: 0), 0)
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 500, durationSeconds: 0), 0)
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: .nan, durationSeconds: 60), 0)
        // As Android: 5,000 m in 1,000 s = 5 m/s.
        XCTAssertEqual(RideHudMetrics.averageSpeedMps(distanceMeters: 5_000, durationSeconds: 1_000), 5)
        let walk = RideHudMetrics.line(persona: .walk, currentSpeedMps: 0, distanceMeters: 0, durationSeconds: 0, unit: .metric)
        XCTAssertEqual(walk.current, "--")
        XCTAssertEqual(walk.average, "--")
        let ride = RideHudMetrics.line(persona: .cycling, currentSpeedMps: -1, distanceMeters: 0, durationSeconds: 10, unit: .metric)
        XCTAssertEqual(ride.current, String(format: "%.1f", locale: Locale.current, 0.0), "a negative speed from Core Location reads 0")
    }

    func testGpsSignalThresholds() {
        XCTAssertEqual(RideHudMetrics.gpsSignal(0), .good)
        XCTAssertEqual(RideHudMetrics.gpsSignal(6.2), .good)
        XCTAssertEqual(RideHudMetrics.gpsSignal(15.0), .good)
        XCTAssertEqual(RideHudMetrics.gpsSignal(15.1), .fair)
        XCTAssertEqual(RideHudMetrics.gpsSignal(30.0), .fair)
        XCTAssertEqual(RideHudMetrics.gpsSignal(30.1), .poor)
        XCTAssertEqual(RideHudMetrics.gpsSignal(nil), .poor)
        XCTAssertEqual(RideHudMetrics.gpsSignal(-1), .poor)
        XCTAssertEqual(RideHudMetrics.gpsSignal(.nan), .poor)
    }

    func testGpsPillShowsTheAccuracyWhenKnown() {
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(nil, unit: .metric), "GPS")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(-1, unit: .metric), "GPS", "Core Location's 'invalid'")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(5.7, unit: .metric), "GPS ±6 m")
        XCTAssertEqual(RideHudMetrics.gpsAccuracyLabel(5.7, unit: .imperial), "GPS ±19 ft")
    }

    func testStartTimeFormatsPerLocaleAndReturnsNilWhenMissing() {
        XCTAssertNil(RideHudMetrics.formatStartTimeLabel(nil, localeCode: "en"))
        let sampleDate = Date(timeIntervalSince1970: 1_735_028_100) // Fixed timestamp
        let deLabel = RideHudMetrics.formatStartTimeLabel(
            sampleDate,
            localeCode: "de",
            timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt
        )
        XCTAssertNotNil(deLabel)
        XCTAssertTrue(deLabel?.contains("Gestartet") == true, "Got: \(deLabel ?? "nil")")
        XCTAssertFalse(deLabel?.contains("%1$@") == true)
    }

    func testMapStatusModelPillsAndLiveChipStates() {
        let healthy = ActiveRideMapStatusModel.resolve(
            trackingState: .tracking,
            gpsAccuracyMeters: 7.4,
            isGpsLostWarningActive: false,
            timeSinceLastGps: 0.2,
            unit: .metric,
            isAutoPaused: false,
            autoPauseEnabled: true,
            autoTripChainingEnabled: true,
            isCurrentRideAutoStarted: true,
            isOffline: true,
            groupPresenceShown: false,
            isLiveSharing: true,
            activeLiveViewers: 3,
            isPowerSaveActive: true,
            liveRideChipText: "2 walking · 3 watching",
            liveRidePersona: .walk,
            liveRideRiders: 2,
            liveRideWatchers: 3
        )
        XCTAssertEqual(healthy.statusPills.map(\.id), ["gps_accuracy", "hands_free", "offline_shield"])
        XCTAssertEqual(healthy.statusPills[0].text, "GPS")
        XCTAssertEqual(healthy.statusPills[0].gpsSignal, .good)
        XCTAssertEqual(healthy.statusPills[0].accessibilityLabel, "GPS ±7 m")
        XCTAssertEqual(healthy.statusPills[1].style, .highlight)
        XCTAssertFalse(healthy.statusPills[1].isSlashed)
        XCTAssertTrue(healthy.statusPills[1].isIconOnly)
        XCTAssertEqual(healthy.liveChip?.text, "2 walking · 3 watching")
        XCTAssertEqual(healthy.liveChipDisplay?.personaSystemImage, RidePersona.walk.systemImage)
        XCTAssertEqual(healthy.liveChipDisplay?.ridersCount, 2)
        XCTAssertEqual(healthy.liveChipDisplay?.watchersCount, 3)
        XCTAssertEqual(healthy.liveChipDisplay?.accessibilityLabel, "2 walking · 3 watching")
        XCTAssertEqual(healthy.powerSavePill?.id, "power_saving")

        let gpsLostAutoPaused = ActiveRideMapStatusModel.resolve(
            trackingState: .gpsLost,
            gpsAccuracyMeters: 7.4,
            isGpsLostWarningActive: true,
            timeSinceLastGps: 18,
            unit: .metric,
            isAutoPaused: true,
            autoPauseEnabled: true,
            autoTripChainingEnabled: false,
            isCurrentRideAutoStarted: false,
            isOffline: true,
            groupPresenceShown: true,
            isLiveSharing: false,
            activeLiveViewers: 0,
            isPowerSaveActive: false
        )
        XCTAssertEqual(gpsLostAutoPaused.statusPills.map(\.id), ["gps_lost", "auto_paused", "hands_free"])
        XCTAssertEqual(gpsLostAutoPaused.statusPills[0].style, .error)
        XCTAssertTrue(gpsLostAutoPaused.statusPills[1].isBlinking)
        XCTAssertTrue(gpsLostAutoPaused.statusPills[1].isIconOnly)
        XCTAssertTrue(gpsLostAutoPaused.statusPills[2].isSlashed)
        XCTAssertTrue(gpsLostAutoPaused.statusPills[2].isIconOnly)
        XCTAssertNil(gpsLostAutoPaused.liveChip)
        XCTAssertNil(gpsLostAutoPaused.liveChipDisplay)
        XCTAssertNil(gpsLostAutoPaused.powerSavePill)
    }

    func testStopSliderMinimumDragDistanceAt375ptWithLivePill() {
        // 375 pt screen - 24 pt outer - 32 pt card padding - 104 pt Live pill - 10 pt gap = 205 pt slider.
        let compactWidth: CGFloat = 375 - 24 - 32 - 104 - 10
        let compactLayout = RideStopSliderPolicy.layout(availableWidth: compactWidth)
        let compactDrag = RideStopSliderPolicy.stopDragDistance(availableWidth: compactWidth)
        XCTAssertGreaterThanOrEqual(compactDrag, 44, "Stop drag must be >= 44 pt at 375 pt width with Live pill shown")
        XCTAssertFalse(RideStopSliderPolicy.shouldStop(translation: -(compactDrag - 1), maxSlide: compactLayout.maxSlide))
        XCTAssertTrue(RideStopSliderPolicy.shouldStop(translation: -compactDrag, maxSlide: compactLayout.maxSlide))

        // 402 pt screen (iPhone 17 Pro): 232 pt slider. Since the v1.9.3 slider came back, the red
        // half travels the whole pause half: 116 pt, commit at 87 pt.
        let regularWidth: CGFloat = 402 - 24 - 32 - 104 - 10
        let regularDrag = RideStopSliderPolicy.stopDragDistance(availableWidth: regularWidth)
        XCTAssertGreaterThanOrEqual(regularDrag, 55, "Stop drag must be >= 55 pt at 402 pt width with Live pill shown")
    }

    func testControlPolicyDisablesActionsWhileLockedOrStopping() {
        XCTAssertTrue(RideHudControlPolicy.isInteractive(isTouchLocked: false, isStopping: false))
        XCTAssertFalse(RideHudControlPolicy.isInteractive(isTouchLocked: true, isStopping: false))
        XCTAssertFalse(RideHudControlPolicy.isInteractive(isTouchLocked: false, isStopping: true))
        XCTAssertFalse(RideHudControlPolicy.isInteractive(isTouchLocked: true, isStopping: true))
    }

    func testStopControlShortRideCancelRestoresPauseAndSecondStop() {
        var state = RideStopControlState()
        var stopCalls = 0

        XCTAssertTrue(state.isInteractive(isTouchLocked: false))
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertTrue(state.isPendingStop)
        XCTAssertFalse(state.isInteractive(isTouchLocked: false))
        XCTAssertFalse(state.beginPendingStop(isTouchLocked: false), "duplicate slide ignored while pending")

        // Pending delay completes and opens short-ride discard confirmation.
        XCTAssertTrue(state.completePendingStop(isTouchLocked: false))
        stopCalls += 1
        XCTAssertEqual(stopCalls, 1)

        // Rider taps Cancel on discard confirmation while recording continues.
        state.resetAfterCancel()
        XCTAssertFalse(state.isPendingStop)
        XCTAssertTrue(state.isInteractive(isTouchLocked: false), "Pause and Stop must be interactive again after Cancel")

        // Rider can Pause, then slide Stop again cleanly.
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertTrue(state.completePendingStop(isTouchLocked: false))
        stopCalls += 1
        XCTAssertEqual(stopCalls, 2)
    }

    func testStopControlLockDuringPendingDelayCancelsStopAndRestoresOnUnlock() {
        var state = RideStopControlState()
        var stopCalls = 0

        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertTrue(state.isPendingStop)

        // Rider locks screen during the 350 ms pending delay.
        state.cancelPending()
        XCTAssertFalse(state.isPendingStop)
        XCTAssertFalse(state.isInteractive(isTouchLocked: true))
        XCTAssertFalse(state.completePendingStop(isTouchLocked: true))
        XCTAssertEqual(stopCalls, 0)

        // Even if completion raced with lock before cancelPending ran, lock blocks dispatch and resets latch.
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertFalse(state.completePendingStop(isTouchLocked: true))
        XCTAssertFalse(state.isPendingStop)
        XCTAssertEqual(stopCalls, 0)

        // Unlock restores both Pause and Stop cleanly so Stop fires once.
        XCTAssertTrue(state.isInteractive(isTouchLocked: false))
        XCTAssertTrue(state.beginPendingStop(isTouchLocked: false))
        XCTAssertTrue(state.completePendingStop(isTouchLocked: false))
        stopCalls += 1
        XCTAssertEqual(stopCalls, 1)
    }

    func testTouchLockAccessibleUnlockFiresOnceAndEnablesSingleStop() {
        var lock = TouchLockHoldController()
        var stop = RideStopControlState()
        var unlockCallbacks = 0
        var stopCalls = 0

        lock.lock()
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(stop.isInteractive(isTouchLocked: lock.isLocked))

        if lock.beginHold() {
            XCTAssertFalse(lock.tick(elapsed: 0.4))
        }
        if lock.unlockViaAccessibility() {
            unlockCallbacks += 1
        }
        // Duplicate accessible unlock and stale timer tick must not fire again.
        XCTAssertFalse(lock.unlockViaAccessibility())
        XCTAssertFalse(lock.tick(elapsed: 1.5))
        XCTAssertEqual(unlockCallbacks, 1)
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(lock.progress, 0)

        XCTAssertTrue(stop.beginPendingStop(isTouchLocked: lock.isLocked))
        XCTAssertTrue(stop.completePendingStop(isTouchLocked: lock.isLocked))
        stopCalls += 1
        XCTAssertEqual(stopCalls, 1)
    }

    func testTouchLockHoldInterruptionCancelsProgressAndBlocksUnlock() {
        var lock = TouchLockHoldController()
        lock.lock()
        XCTAssertTrue(lock.beginHold())
        XCTAssertFalse(lock.tick(elapsed: 0.7))
        XCTAssertGreaterThan(lock.progress, 0.5)

        // Interruption (resignActive / background / disappear) cancels the hold.
        lock.cancelHold()
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(lock.isHolding)
        XCTAssertEqual(lock.progress, 0)
        XCTAssertFalse(lock.tick(elapsed: 1.3))
        XCTAssertTrue(lock.isLocked)
    }

    func testHudStringsAreTranslatedAcrossAllSevenLanguages() throws {
        let keys = [
            "Hands-free",
            "Started %1$@",
            "Slide to finish",
            "Stopping...",
            "Resume",
            "Pause",
            "Avg Pace",
            "Avg Speed",
            "Lock",
            "Locked",
            "Hold 1.2s to unlock",
            "Unlocking...",
            "Unlock controls",
            "Double-tap to unlock",
            "Storage almost full — free space to resume",
        ]
        let locales = ["de", "es", "fr", "hi", "ja", "zh-Hans"]
        let catalogURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("track-me-ios/Localizable.xcstrings")
        let root = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL)) as? [String: Any]
        )
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], key)
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], key)
            for locale in locales {
                let unit = (localizations[locale] as? [String: Any])?["stringUnit"] as? [String: Any]
                XCTAssertEqual(unit?["state"] as? String, "translated", "\(locale) \(key)")
                let value = unit?["value"] as? String ?? ""
                XCTAssertFalse(value.isEmpty, "\(locale) \(key)")
                if key.contains("%1$@") {
                    XCTAssertTrue(value.contains("%1$@"), "\(locale) \(key) must keep %1$@ placeholder")
                }
            }
        }
        // Confirm #61 World string keys survived the Localizable.xcstrings merge.
        XCTAssertNotNil(strings["World: %1$@ min to go"])
        XCTAssertNotNil(strings["World: City Park"])
    }
}
