import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-469 / SCOPE_1.9.8 §15: Renders the refreshed iOS ride screen HUD and top-left status column
/// in light, dark, imperial, live sharing, and Hindi AccessibilityLarge modes. Set
/// `TEST_RUNNER_TRACKME_RENDER_DIR` to write PNGs for visual inspection.
@MainActor
final class ActiveRideHudRenderTests: XCTestCase {

    func testRefreshedRideHudRendersAcrossConfigurationsAndLocales() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }

        let sampleStart = Date(timeIntervalSince1970: 1_735_028_100)
        let configs: [(name: String, scheme: ColorScheme, localeCode: String, size: DynamicTypeSize, persona: RidePersona, unit: UnitSystem, paused: Bool, live: Bool, autoStarted: Bool)] = [
            ("ios_ride_walk_light", .light, "en", .large, .walk, .metric, false, true, false),
            ("ios_ride_run_dark_imperial", .dark, "en", .large, .run, .imperial, false, true, true),
            ("ios_ride_cycle_dark", .dark, "en", .large, .cycling, .metric, false, false, false),
            ("ios_ride_walk_paused_hi", .light, "hi", .accessibility1, .walk, .metric, true, false, false),
        ]

        let previousLang = UserDefaults.standard.string(forKey: "appLanguage")
        defer {
            if let previousLang {
                UserDefaults.standard.set(previousLang, forKey: "appLanguage")
            } else {
                UserDefaults.standard.removeObject(forKey: "appLanguage")
            }
        }

        for cfg in configs {
            UserDefaults.standard.set(cfg.localeCode, forKey: "appLanguage")
            let line = RideHudMetrics.line(
                persona: cfg.persona,
                currentSpeedMps: cfg.persona == .cycling ? 24.5 / 3.6 : 6.0 / 3.6,
                distanceMeters: cfg.persona == .cycling ? 14_200 : 2_500,
                durationSeconds: 1_500,
                unit: cfg.unit
            )
            let statusModel = ActiveRideMapStatusModel.resolve(
                trackingState: cfg.paused ? .paused : .tracking,
                gpsAccuracyMeters: 6.2,
                isGpsLostWarningActive: false,
                timeSinceLastGps: 0.4,
                unit: cfg.unit,
                isAutoPaused: false,
                autoPauseEnabled: true,
                autoTripChainingEnabled: true,
                isCurrentRideAutoStarted: cfg.autoStarted,
                isOffline: false,
                groupPresenceShown: false,
                isLiveSharing: cfg.live,
                activeLiveViewers: cfg.live ? 3 : 0,
                isPowerSaveActive: false
            )

            let scene = ZStack {
                (cfg.scheme == .dark ? Color(hex: 0x161E29) : Color(hex: 0xDCE5EB))
                VStack {
                    HStack(alignment: .top, spacing: 12) {
                        ActiveRideMapStatusColumn(model: statusModel)
                        VStack(spacing: 14) {
                            Image(systemName: "map")
                                .font(.title2)
                                .frame(width: 48, height: 48)
                                .background(.regularMaterial, in: Circle())
                            Image(systemName: "location.fill")
                                .font(.title2)
                                .frame(width: 48, height: 48)
                                .background(.regularMaterial, in: Circle())
                        }
                    }
                    .padding(.top, 52)
                    .padding(.horizontal, 12)

                    Spacer()

                    ActiveRideHUD(
                        trackingState: cfg.paused ? .paused : .tracking,
                        persona: cfg.persona,
                        isAutoPaused: false,
                        isLiveSharing: cfg.live,
                        isLiveShareStarting: false,
                        isLiveShareAuthenticated: true,
                        isOffline: false,
                        duration: "25:00",
                        elapsedDuration: "26:10",
                        speedLabel: line.kind == .pace ? LocalizationHelper.localized("Pace", localeCode: cfg.localeCode) : LocalizationHelper.localized("Speed", localeCode: cfg.localeCode),
                        speedValue: line.current,
                        speedUnit: line.unit,
                        speedAccessibilityValue: line.currentAccessibility,
                        avgSpeedValue: line.average,
                        avgSpeedAccessibilityValue: line.averageAccessibility,
                        rideStartTime: sampleStart,
                        distanceValue: UnitFormatter.distanceValue(meters: cfg.persona == .cycling ? 14_200 : 2_500, unit: cfg.unit),
                        distanceUnit: UnitFormatter.distanceUnitLabel(cfg.unit),
                        distanceAccessibilityValue: UnitFormatter.distance(meters: cfg.persona == .cycling ? 14_200 : 2_500, unit: cfg.unit),
                        showsStationaryHint: false,
                        activeLiveViewers: cfg.live ? 3 : 0,
                        onPauseToggle: {},
                        onStop: {},
                        onStartShare: {},
                        onStopShare: {},
                        onShareLink: {},
                        onCopyLink: {},
                        onShareAuthRequired: {}
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                }
            }
            .frame(width: 402, height: 874)
            .environment(\.colorScheme, cfg.scheme)
            .environment(\.dynamicTypeSize, cfg.size)
            .environment(\.locale, Locale(identifier: cfg.localeCode))

            let renderer = ImageRenderer(content: scene)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage, "Rendered \(cfg.name)")
            XCTAssertGreaterThan(image.size.width, 0, cfg.name)
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(cfg.name).png"))
            }
        }
    }
}
