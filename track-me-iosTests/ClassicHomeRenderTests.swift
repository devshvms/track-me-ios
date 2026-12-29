import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-470 / SCOPE_1.9.8 §6 + `#artboard-Main`: Renders Classic Home parity cards + floating Start
/// dock + 3-tab preview in light, dark, and Hindi AccessibilityLarge modes. Set
/// `TEST_RUNNER_TRACKME_RENDER_DIR` to save PNGs.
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
            persona: .walk,
            startedAtEpochMillis: Int64(lastTripDate.timeIntervalSince1970 * 1_000),
            distanceMeters: 3_200,
            activeDurationMillis: 2_520_000,
            avgSpeedMps: 3.2 / 0.7 / 3.6,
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
            displayStreakWeeks: 4,
            latestActivity: recent,
            weeklyBuckets: bucketHistory,
            personaCounts: [HomePersonaCount(persona: .walk, count: 6)],
            insight: nil
        )
        let routePoints = [
            HomeDashboardRoutePoint(latitude: 12.971, longitude: 77.594),
            HomeDashboardRoutePoint(latitude: 12.973, longitude: 77.596),
            HomeDashboardRoutePoint(latitude: 12.976, longitude: 77.599),
            HomeDashboardRoutePoint(latitude: 12.978, longitude: 77.603),
        ]
        let snapshot = GamificationEngine.deriveSnapshot(facts: summary.toGamificationFacts())

        let configs: [(name: String, scheme: ColorScheme, localeCode: String, size: DynamicTypeSize, liveRideOn: Bool)] = [
            ("ios_classic_home_light", .light, "en", .large, true),
            ("ios_classic_home_dark", .dark, "en", .large, true),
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

            let sceneHeight: CGFloat = cfg.size >= .accessibility1 ? 1120 : 874
            let bgColor = cfg.scheme == .dark ? Color(hex: 0x0E141C) : Color(hex: 0xF5F8FB)
            let scene = ZStack(alignment: .bottom) {
                bgColor
                VStack(spacing: 12) {
                    HomeViewToggle(selection: .constant(.classic), usesLightStyle: true)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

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
                    ClassicRecapCard(
                        title: cfg.localeCode == "en" ? "Your December recap is ready" : nil,
                        subtitle: cfg.localeCode == "en" ? "1,243 km · 8 trips · 2 countries" : nil,
                        onOpenRecap: {},
                        onClose: {}
                    )
                    if cfg.liveRideOn {
                        ClassicLiveRideCard(liveRideActive: false, onOpenLiveRide: {})
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 152)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                VStack(spacing: 10) {
                    ClassicStartDock(
                        selectedPersona: .walk,
                        onOpenStartSheet: {},
                        onStartImmediately: {}
                    )
                    .padding(.horizontal, 16)

                    HStack {
                        tabPreview(icon: "house", label: LocalizationHelper.localized("Home"), selected: true, scheme: cfg.scheme)
                        tabPreview(icon: "clock", label: LocalizationHelper.localized("History"), selected: false, scheme: cfg.scheme)
                        tabPreview(icon: "person", label: LocalizationHelper.localized("You"), selected: false, scheme: cfg.scheme)
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 18)
                    .background(cfg.scheme == .dark ? Color(hex: 0x111827) : Color.white)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(cfg.scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08))
                            .frame(height: 0.5)
                    }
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

    func testTabBarAppearanceLeavesDefaultUntouchedWhenClassicLayoutOff() {
        let off = ContentView.tabBarAppearance(classicLayoutOn: false)
        XCTAssertNil(off.scrollEdge)
        XCTAssertNil(off.standard.backgroundColor)
        XCTAssertNil(off.standard.stackedLayoutAppearance.selected.iconColor)
        XCTAssertNil(off.standard.stackedLayoutAppearance.normal.iconColor)

        let on = ContentView.tabBarAppearance(classicLayoutOn: true)
        XCTAssertNotNil(on.scrollEdge)
        XCTAssertNotNil(on.standard.backgroundColor)
        XCTAssertNotNil(on.standard.stackedLayoutAppearance.selected.iconColor)
        XCTAssertNotNil(on.standard.stackedLayoutAppearance.normal.iconColor)
    }

    private func tabPreview(icon: String, label: String, selected: Bool, scheme: ColorScheme) -> some View {
        let selectedColor = scheme == .dark ? Color(hex: 0x29B6F6) : Color(hex: 0x0077B6)
        let normalColor = scheme == .dark ? Color(hex: 0x94A3B8) : Color(hex: 0x475569)
        return VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: selected ? .semibold : .regular))
            Text(label)
                .font(.caption2.weight(selected ? .semibold : .regular))
        }
        .foregroundStyle(selected ? selectedColor : normalColor)
        .frame(maxWidth: .infinity)
    }
}
