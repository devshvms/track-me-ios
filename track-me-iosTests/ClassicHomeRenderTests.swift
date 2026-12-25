import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-470 / SCOPE_1.9.8 §6: Renders Classic Home canvas card views + floating Start dock in light,
/// dark, and Hindi AccessibilityLarge modes. Set `TEST_RUNNER_TRACKME_RENDER_DIR` to save PNGs.
@MainActor
final class ClassicHomeRenderTests: XCTestCase {

    func testClassicHomeCardViewsRenderAcrossThemesAndLocales() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }

        let catalog = try WorldCatalog.bundled()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 21)))
        let lastTripDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 17)))

        let weekBucket = HomeWeeklyBucket(
            weekStartEpochDay: HomeCalendar.epochDay(for: monday, timeZone: calendar.timeZone),
            activityCount: 2,
            distanceMeters: 24_640,
            activeDurationMillis: 6_120_000,
            distanceByPersona: [
                HomePersonaDistance(persona: .cycling, distanceMeters: 21_400),
                HomePersonaDistance(persona: .walk, distanceMeters: 3_240),
            ]
        )
        let bucketHistory = [1_200_000, 2_700_000, 4_200_000, 6_120_000].enumerated().map { idx, dur in
            HomeWeeklyBucket(
                weekStartEpochDay: weekBucket.weekStartEpochDay - (3 - idx) * 7,
                activityCount: idx + 1,
                distanceMeters: Double((idx + 1) * 6_000),
                activeDurationMillis: Int64(dur),
                distanceByPersona: []
            )
        }
        let recent = HomeRecentActivity(
            localId: UUID(),
            persona: .cycling,
            startedAtEpochMillis: Int64(lastTripDate.timeIntervalSince1970 * 1_000),
            distanceMeters: 21_400,
            activeDurationMillis: 3_600_000,
            avgSpeedMps: 21.4 / 3.6,
            hasRoute: true
        )
        let summary = HomeDashboardSummary(
            currentWeek: weekBucket,
            lifetimeActivityCount: 9,
            lifetimeDistanceMeters: 85_000,
            lifetimeActiveDurationMillis: 164 * 60_000,
            gamificationActivityCount: 9,
            gamificationActiveDurationMillis: 164 * 60_000,
            levelAchievements: [],
            displayStreakWeeks: 3,
            latestActivity: recent,
            weeklyBuckets: bucketHistory,
            personaCounts: [HomePersonaCount(persona: .cycling, count: 6)],
            insight: nil
        )
        let routePoints = [
            HomeDashboardRoutePoint(latitude: 12.971, longitude: 77.594),
            HomeDashboardRoutePoint(latitude: 12.975, longitude: 77.602),
            HomeDashboardRoutePoint(latitude: 12.982, longitude: 77.610),
        ]
        let snapshot = GamificationEngine.deriveSnapshot(facts: summary.toGamificationFacts())

        let configs: [(name: String, scheme: ColorScheme, localeCode: String, size: DynamicTypeSize, liveRideOn: Bool)] = [
            ("ios_classic_home_light", .light, "en", .large, true),
            ("ios_classic_home_dark", .dark, "en", .large, false),
            ("ios_classic_home_hi", .light, "hi", .accessibility1, true),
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
            let model = ClassicHomeCards.make(
                gamificationMillis: summary.gamificationActiveDurationMillis,
                week: WorldWeekNumbers(trips: 2, distanceMeters: 24_640, activeMillis: 6_120_000),
                weekStart: monday,
                weekGoal: 3,
                lastTripStartedAt: lastTripDate,
                hasLastTrip: true,
                recapReady: true,
                liveRideOn: cfg.liveRideOn,
                unit: .metric,
                catalog: catalog,
                localeCode: cfg.localeCode,
                referenceYear: 2026,
                calendar: calendar
            )

            let sceneHeight: CGFloat = cfg.size >= .accessibility1 ? 1560 : 1240
            let scene = ZStack(alignment: .bottom) {
                Color(uiColor: .systemGroupedBackground)
                VStack(spacing: 12) {
                    ClassicThisWeekCard(
                        summary: summary,
                        thisWeek: model.thisWeek,
                        hasSampleRide: false,
                        unit: .metric,
                        onTapGoalRing: {}
                    )
                    ClassicLevelCard(
                        snapshot: snapshot,
                        level: model.level,
                        onOpenProgress: {}
                    )
                    ClassicLastTripCard(
                        recent: recent,
                        routePoints: routePoints,
                        dateText: model.lastTripDate,
                        unit: .metric,
                        onOpen: {},
                        onOpenHistory: {}
                    )
                    ClassicRecapCard(onOpenRecap: {})
                    if cfg.liveRideOn {
                        ClassicLiveRideCard(liveRideActive: false, onOpenLiveRide: {})
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 64)
                .padding(.bottom, 118)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                VStack(spacing: 0) {
                    HomeViewToggle(selection: .constant(.classic))
                        .padding(.top, 8)
                    Spacer()
                    ClassicStartDock(
                        selectedPersona: .cycling,
                        onOpenStartSheet: {},
                        onStartImmediately: {}
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, HomeIdleBackdrop.attributionStrip + 6)
                }
            }
            .frame(width: 402, height: sceneHeight)
            .environment(\.colorScheme, cfg.scheme)
            .environment(\.dynamicTypeSize, cfg.size)
            .environment(\.locale, Locale(identifier: cfg.localeCode))

            let renderer = ImageRenderer(content: scene)
            renderer.scale = 3
            let image = try XCTUnwrap(renderer.uiImage, cfg.name)
            XCTAssertGreaterThan(image.size.width, 0, cfg.name)
            if let outDir, let png = image.pngData() {
                try png.write(to: outDir.appendingPathComponent("\(cfg.name).png"))
            }
        }
    }
}
