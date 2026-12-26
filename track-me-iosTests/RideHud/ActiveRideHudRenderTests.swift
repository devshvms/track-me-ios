import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-469 / SCOPE_1.9.8 §15 + `#artboard-Ride`: Renders the refreshed iOS ride screen HUD and
/// top-left status column in dark live, light live, dark share-off, and Hindi AccessibilityLarge modes.
/// Set `TEST_RUNNER_TRACKME_RENDER_DIR` to write PNGs for visual inspection.
@MainActor
final class ActiveRideHudRenderTests: XCTestCase {

    func testRefreshedRideHudRendersAcrossConfigurationsAndLocales() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }

        let sampleStart = Date(timeIntervalSince1970: 1_735_028_100)
        let configs: [(name: String, scheme: ColorScheme, localeCode: String, size: DynamicTypeSize, persona: RidePersona, unit: UnitSystem, paused: Bool, live: Bool, riders: Int?, watchers: Int?, handsFree: Bool)] = [
            ("ios_ride_walk_dark_live", .dark, "en", .large, .walk, .metric, true, true, 2, 3, false),
            ("ios_ride_walk_light_live", .light, "en", .large, .walk, .metric, false, true, 2, 3, true),
            ("ios_ride_cycle_dark_share_off", .dark, "en", .large, .cycling, .metric, false, false, nil, nil, true),
            ("ios_ride_walk_paused_hi_ax1", .light, "hi", .accessibility1, .walk, .metric, true, false, nil, nil, false),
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
            let sampleDistance: Double = cfg.persona == .cycling ? 6_640 : 1_620
            let sampleDuration: TimeInterval = 1_122 // 18:42
            let line = RideHudMetrics.line(
                persona: cfg.persona,
                currentSpeedMps: cfg.persona == .cycling ? 24.5 / 3.6 : 5.4 / 3.6,
                distanceMeters: sampleDistance,
                durationSeconds: sampleDuration,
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
                autoTripChainingEnabled: cfg.handsFree,
                isCurrentRideAutoStarted: false,
                isOffline: false,
                groupPresenceShown: false,
                isLiveSharing: cfg.live,
                activeLiveViewers: cfg.watchers ?? 0,
                isPowerSaveActive: false,
                liveRidePersona: cfg.live ? cfg.persona : nil,
                liveRideRiders: cfg.riders,
                liveRideWatchers: cfg.watchers
            )

            let scene = ZStack {
                (cfg.scheme == .dark ? Color(hex: 0x161E29) : Color(hex: 0xDCE5EB))
                VStack {
                    HStack(alignment: .top, spacing: 12) {
                        ActiveRideMapStatusColumn(model: statusModel)
                        VStack(spacing: 14) {
                            Image(systemName: "square.3.layers.3d")
                                .font(.title3)
                                .foregroundStyle(cfg.scheme == .dark ? Color.white : Color(hex: 0x0F172A))
                                .frame(width: 48, height: 48)
                                .background(
                                    cfg.scheme == .dark ? Color(hex: 0x141C24).opacity(0.92) : Color.white.opacity(0.94),
                                    in: Circle()
                                )
                                .overlay(
                                    Circle().stroke(
                                        cfg.scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                                        lineWidth: 1
                                    )
                                )
                            Image(systemName: "scope")
                                .font(.title3)
                                .foregroundStyle(cfg.scheme == .dark ? Color.white : Color(hex: 0x0F172A))
                                .frame(width: 48, height: 48)
                                .background(
                                    cfg.scheme == .dark ? Color(hex: 0x141C24).opacity(0.92) : Color.white.opacity(0.94),
                                    in: Circle()
                                )
                                .overlay(
                                    Circle().stroke(
                                        cfg.scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                                        lineWidth: 1
                                    )
                                )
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
                        duration: "18:42",
                        elapsedDuration: "19:10",
                        speedLabel: line.kind == .pace ? LocalizationHelper.localized("Pace", localeCode: cfg.localeCode) : LocalizationHelper.localized("Speed", localeCode: cfg.localeCode),
                        speedValue: line.current,
                        speedUnit: line.unit,
                        speedAccessibilityValue: line.currentAccessibility,
                        avgSpeedValue: line.average,
                        avgSpeedAccessibilityValue: line.averageAccessibility,
                        rideStartTime: sampleStart,
                        distanceValue: UnitFormatter.distanceValue(meters: sampleDistance, unit: cfg.unit),
                        distanceUnit: UnitFormatter.distanceUnitLabel(cfg.unit),
                        distanceAccessibilityValue: UnitFormatter.distance(meters: sampleDistance, unit: cfg.unit),
                        showsStationaryHint: false,
                        activeLiveViewers: cfg.watchers ?? 0,
                        liveRideActive: cfg.live,
                        onOpenLiveRideSheet: {},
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
