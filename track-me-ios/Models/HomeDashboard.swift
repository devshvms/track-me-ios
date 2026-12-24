import Foundation

nonisolated struct HomePersonaDistance: Codable, Equatable, Sendable {
    let persona: RidePersona
    let distanceMeters: Double
}

nonisolated struct HomeWeeklyBucket: Codable, Equatable, Sendable {
    let weekStartEpochDay: Int
    let activityCount: Int
    let distanceMeters: Double
    let activeDurationMillis: Int64
    let distanceByPersona: [HomePersonaDistance]
}

nonisolated struct HomeRecentActivity: Codable, Equatable, Sendable {
    let localId: UUID
    let persona: RidePersona
    let startedAtEpochMillis: Int64
    let distanceMeters: Double
    let activeDurationMillis: Int64
    let avgSpeedMps: Double
    let hasRoute: Bool
}

nonisolated struct HomePersonaCount: Codable, Equatable, Sendable {
    let persona: RidePersona
    let count: Int
}

nonisolated enum HomeInsightMetric: String, Codable, Sendable {
    case distance
    case activeDuration
}

nonisolated enum HomeInsightDirection: String, Codable, Sendable {
    case lower
    case stable
    case higher
}

nonisolated struct HomeInsightPeriod: Codable, Equatable, Sendable {
    let startEpochDay: Int
    let endEpochDay: Int
}

nonisolated enum HomeInsight: Codable, Equatable, Sendable {
    case returning(persona: RidePersona, inactiveDays: Int)
    case periodComparison(
        metric: HomeInsightMetric,
        direction: HomeInsightDirection,
        currentPeriod: HomeInsightPeriod,
        comparisonPeriod: HomeInsightPeriod,
        currentValue: Double,
        comparisonValue: Double,
        percentDelta: Double
    )
    case dominantPersona(
        persona: RidePersona,
        personaCount: Int,
        totalCount: Int,
        windowStartEpochDay: Int,
        windowEndEpochDay: Int
    )
    /// TASK-380 (v1.9.5): Bridges the 1-to-3 ride cliff by surfacing factual progress + 1-tap export.
    case earlyJourney(
        rideCount: Int,
        totalDistanceMeters: Double,
        latestPersona: RidePersona,
        latestLocalId: UUID,
        latestHasRoute: Bool
    )

    var analyticsValue: String {
        switch self {
        case .returning: "return"
        case .periodComparison: "period_comparison"
        case .dominantPersona: "dominant_persona"
        case let .earlyJourney(rideCount, _, _, _, _):
            rideCount <= 1 ? "early_journey_1" : "early_journey_2"
        }
    }
}

nonisolated struct HomeDashboardSummary: Codable, Equatable, Sendable {
    let currentWeek: HomeWeeklyBucket
    let lifetimeActivityCount: Int
    let lifetimeDistanceMeters: Double
    let lifetimeActiveDurationMillis: Int64
    /// TASK-275: the same two lifetime facts, counting recorded rides only.
    ///
    /// Levels and activity milestones read these; every dashboard surface keeps reading the
    /// unfiltered pair above, because an imported ride is still the rider's ride and belongs in
    /// their totals, their history and their week. What it does not do is earn progress.
    let gamificationActivityCount: Int
    let gamificationActiveDurationMillis: Int64
    /// TASK-276: when each level was reached and what earned it. Derived, never stored.
    let levelAchievements: [GamificationLedger.LevelAchievement]
    let displayStreakWeeks: Int
    let latestActivity: HomeRecentActivity?
    /// Oldest to newest, including zero weeks, so the chart never shifts meaning.
    let weeklyBuckets: [HomeWeeklyBucket]
    let personaCounts: [HomePersonaCount]
    let insight: HomeInsight?

    var historyBucket: String {
        switch lifetimeActivityCount {
        case 0: "empty"
        case 1, 2: "early"
        default: "established"
        }
    }

    static func empty(now: Date = Date(), timeZone: TimeZone = .current) -> HomeDashboardSummary {
        let today = HomeCalendar.epochDay(for: now, timeZone: timeZone)
        let week = HomeCalendar.mondayEpochDay(containing: today)
        return HomeDashboardSummary(
            currentWeek: HomeWeeklyBucket(
                weekStartEpochDay: week,
                activityCount: 0,
                distanceMeters: 0,
                activeDurationMillis: 0,
                distanceByPersona: []
            ),
            lifetimeActivityCount: 0,
            lifetimeDistanceMeters: 0,
            lifetimeActiveDurationMillis: 0,
            gamificationActivityCount: 0,
            gamificationActiveDurationMillis: 0,
            levelAchievements: GamificationLedger.derive([]),
            displayStreakWeeks: 0,
            latestActivity: nil,
            weeklyBuckets: [],
            personaCounts: [],
            insight: nil
        )
    }
}

nonisolated struct HomeDashboardRideMetadata: Equatable, Sendable {
    let localId: UUID
    let persona: RidePersona
    let startedAt: Date
    let startZoneId: String?
    let distanceMeters: Double
    let activeDurationMillis: Int64
    let avgSpeedMps: Double
    let pointCount: Int
    /// TASK-275: RECORDED or IMPORTED; only the former earns levels and milestones.
    let sourceRaw: String
}

nonisolated enum HomePresentationMode: Equatable, Sendable {
    case idleDashboard
    case activeTrackingMap
    case explicitGroupMap
}

nonisolated enum HomePresentationModePolicy {
    static func resolve(isTrackingIdle: Bool, explicitGroupMap: Bool) -> HomePresentationMode {
        if !isTrackingIdle { return .activeTrackingMap }
        if explicitGroupMap { return .explicitGroupMap }
        return .idleDashboard
    }
}

/// TASK-446 (Product, 23 Dec, option A): the idle Home backdrop. TASK-244/249 faded the map itself
/// to 10% and blurred it, and Apple's Maps logo and Legal link, drawn inside the map, faded and
/// blurred with it. The map is now drawn at full strength under the app background at 90% (the same
/// ~10% look), clear over a strip at the map's bottom where the attribution sits, and the dashboard
/// stops above that strip. Matches Android's `HomeIdleBackdrop`.
nonisolated enum HomeIdleBackdrop {
    /// The app background's share over the map: 90%, so the map shows at ~10%, as it did.
    static let scrimOpacity: Double = 0.9
    /// The clear strip at the map's bottom. Apple's mark sits ~11 pt up and is ~16 pt tall.
    static let attributionStrip: CGFloat = 32
    /// The scrim fades out over this height just above the strip, instead of ending in a hard edge.
    static let fade: CGFloat = 24

    /// Gradient stops, top to bottom, as (location, scrim opacity) for a map `height` points tall.
    static func stops(height: CGFloat) -> [(location: CGFloat, opacity: Double)] {
        guard height > 0, height.isFinite else { return [(0, scrimOpacity), (1, scrimOpacity)] }
        let clearFrom = 1 - min(1, attributionStrip / height)
        let fadeFraction = min(clearFrom, fade / height)
        return [(0, scrimOpacity), (clearFrom - fadeFraction, scrimOpacity), (clearFrom, 0), (1, 0)]
    }
}

/// TASK-446: Apple's Maps logo and Legal link are drawn inside the map's safe area, and Apple
/// requires them to stay visible. The ride HUD and the group-map controls sit over the bottom of
/// the map, so the map is inset by their measured height. Idle Home is left alone here: its map
/// is faded and blurred as a whole, which is a separate decision (Product, TASK-446).
nonisolated enum HomeMapAttributionInset {
    static func bottom(mode: HomePresentationMode, bottomChromeHeight: CGFloat) -> CGFloat {
        guard mode != .idleDashboard, bottomChromeHeight.isFinite else { return 0 }
        return max(0, bottomChromeHeight)
    }
}

nonisolated enum HomeDashboardSelector {
    private static let chartWeeks = 8
    private static let insightActiveWeeks = 8
    private static let stableDeadbandPercent = 10.0

    static func select(
        rides: [HomeDashboardRideMetadata],
        now: Date = Date(),
        fallbackTimeZone: TimeZone = .current,
        cloudLifetimeDurationMillis: Int64 = 0,
        cloudLifetimeDistanceMeters: Double = 0.0,
        cloudLifetimeActivityCount: Int = 0,
        joinedLegs: [[UUID]] = []
    ) -> HomeDashboardSummary {
        let today = HomeCalendar.epochDay(for: now, timeZone: fallbackTimeZone)
        let currentWeekStart = HomeCalendar.mondayEpochDay(containing: today)
        let sorted = rides.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
            return $0.localId.uuidString > $1.localId.uuidString
        }
        let grouped = Dictionary(grouping: sorted) {
            HomeCalendar.mondayEpochDay(containing: localEpochDay($0, fallbackTimeZone: fallbackTimeZone))
        }
        let chartBuckets = (0..<chartWeeks).reversed().map { weeksAgo in
            let start = currentWeekStart - weeksAgo * 7
            return weeklyBucket(start: start, rides: grouped[start] ?? [])
        }
        let currentWeek = chartBuckets.last ?? weeklyBucket(start: currentWeekStart, rides: [])
        let activeWeekStarts = grouped.keys.sorted(by: >)
        let recentActiveWeeks = Set(activeWeekStarts.prefix(insightActiveWeeks))
        let recentPersonaRides = sorted.filter {
            recentActiveWeeks.contains(
                HomeCalendar.mondayEpochDay(
                    containing: localEpochDay($0, fallbackTimeZone: fallbackTimeZone)
                )
            )
        }
        let personaCounts = RidePersona.allCases.compactMap { persona -> HomePersonaCount? in
            let count = recentPersonaRides.lazy.filter { $0.persona == persona }.count
            return count > 0 ? HomePersonaCount(persona: persona, count: count) : nil
        }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return personaOrder($0.persona) < personaOrder($1.persona)
        }

        let earned = sorted.filter { RideSource.earnsProgress($0.sourceRaw) }
        // Count each group once while keeping each original contribution on its actual date.
        // The legacy aggregate includes imported trips, so it cannot supply progress credit.
        let qualifying = Set(sorted.map(\.localId))
        let recorded = Set(earned.map(\.localId))
        let groupedCount = joinedLegs.reduce(0) { $0 + max(0, qualifying.intersection($1).count - 1) }
        let groupedEarned = joinedLegs.reduce(0) { $0 + max(0, recorded.intersection($1).count - 1) }
        // TASK-442: the cloud floors stay when joins exist. A phone can hold only part of the
        // history (periodic sync loads the newest 10), so zeroing them dropped levels the moment a
        // rider joined two rides. A join adds no cloud credit: legs stay separate cloud rides, the
        // caller already removes the duplicate legs from the count, and duration doesn't double.
        // (The cloud total has always included imports; joins don't change that.)
        let progressDuration = cloudLifetimeDurationMillis
        let progressCount = cloudLifetimeActivityCount
        return HomeDashboardSummary(
            currentWeek: currentWeek,
            lifetimeActivityCount: max(sorted.count - groupedCount, cloudLifetimeActivityCount),
            lifetimeDistanceMeters: max(sorted.reduce(0) { $0 + $1.distanceMeters }, cloudLifetimeDistanceMeters),
            lifetimeActiveDurationMillis: max(sorted.reduce(Int64(0)) { $0 + $1.activeDurationMillis }, cloudLifetimeDurationMillis),
            gamificationActivityCount: max(earned.count - groupedEarned, progressCount),
            gamificationActiveDurationMillis: max(earned.reduce(Int64(0)) { $0 + $1.activeDurationMillis }, progressDuration),
            levelAchievements: GamificationLedger.derive(
                rides: earned.map {
                    GamificationLedger.RideFact(
                        atEpochMillis: Int64($0.startedAt.timeIntervalSince1970 * 1_000),
                        personaRaw: $0.persona.rawValue,
                        activeDurationMillis: $0.activeDurationMillis,
                        distanceMeters: $0.distanceMeters
                    )
                },
                cloudLifetimeDurationMillis: progressDuration
            ),
            displayStreakWeeks: displayStreak(activeWeeks: activeWeekStarts, currentWeek: currentWeekStart),
            latestActivity: sorted.first.map {
                HomeRecentActivity(
                    localId: $0.localId,
                    persona: $0.persona,
                    startedAtEpochMillis: Int64($0.startedAt.timeIntervalSince1970 * 1_000),
                    distanceMeters: $0.distanceMeters,
                    activeDurationMillis: $0.activeDurationMillis,
                    avgSpeedMps: $0.avgSpeedMps,
                    hasRoute: $0.pointCount > 0
                )
            },
            weeklyBuckets: chartBuckets,
            personaCounts: personaCounts,
            insight: selectInsight(
                rides: sorted,
                grouped: grouped,
                activeWeekStarts: activeWeekStarts,
                currentWeekStart: currentWeekStart,
                today: today,
                fallbackTimeZone: fallbackTimeZone
            )
        )
    }

    private static func selectInsight(
        rides: [HomeDashboardRideMetadata],
        grouped: [Int: [HomeDashboardRideMetadata]],
        activeWeekStarts: [Int],
        currentWeekStart: Int,
        today: Int,
        fallbackTimeZone: TimeZone
    ) -> HomeInsight? {
        guard !rides.isEmpty else { return nil }
        if rides.count < 3, let latest = rides.first {
            return .earlyJourney(
                rideCount: rides.count,
                totalDistanceMeters: rides.reduce(0) { $0 + $1.distanceMeters },
                latestPersona: latest.persona,
                latestLocalId: latest.localId,
                latestHasRoute: latest.pointCount > 0
            )
        }
        if let returning = returnAfterInactivity(rides, fallbackTimeZone: fallbackTimeZone) {
            return returning
        }
        if let comparison = previousActiveWeekComparison(
            grouped: grouped,
            activeWeekStarts: activeWeekStarts,
            currentWeekStart: currentWeekStart,
            today: today,
            fallbackTimeZone: fallbackTimeZone
        ) {
            return comparison
        }
        if let comparison = fourWeekComparison(
            grouped: grouped,
            activeWeekStarts: activeWeekStarts,
            currentWeekStart: currentWeekStart
        ) {
            return comparison
        }
        return dominantPersona(
            rides: rides,
            activeWeekStarts: activeWeekStarts,
            fallbackTimeZone: fallbackTimeZone
        )
    }

    private static func returnAfterInactivity(
        _ rides: [HomeDashboardRideMetadata],
        fallbackTimeZone: TimeZone
    ) -> HomeInsight? {
        let latest = localEpochDay(rides[0], fallbackTimeZone: fallbackTimeZone)
        let previous = localEpochDay(rides[1], fallbackTimeZone: fallbackTimeZone)
        let inactiveDays = latest - previous
        guard inactiveDays >= 14 else { return nil }
        return .returning(persona: rides[0].persona, inactiveDays: inactiveDays)
    }

    private static func previousActiveWeekComparison(
        grouped: [Int: [HomeDashboardRideMetadata]],
        activeWeekStarts: [Int],
        currentWeekStart: Int,
        today: Int,
        fallbackTimeZone: TimeZone
    ) -> HomeInsight? {
        let current = grouped[currentWeekStart] ?? []
        guard !current.isEmpty,
              let comparisonStart = activeWeekStarts.first(where: {
                  $0 < currentWeekStart && currentWeekStart - $0 <= 28
              }) else { return nil }
        let elapsedDay = today - currentWeekStart
        let comparisonEnd = comparisonStart + elapsedDay
        let comparisonRides = (grouped[comparisonStart] ?? []).filter {
            localEpochDay($0, fallbackTimeZone: fallbackTimeZone) <= comparisonEnd
        }
        return comparison(
            currentValue: current.reduce(0) { $0 + $1.distanceMeters },
            comparisonValue: comparisonRides.reduce(0) { $0 + $1.distanceMeters },
            current: HomeInsightPeriod(startEpochDay: currentWeekStart, endEpochDay: today),
            previous: HomeInsightPeriod(startEpochDay: comparisonStart, endEpochDay: comparisonEnd)
        )
    }

    private static func fourWeekComparison(
        grouped: [Int: [HomeDashboardRideMetadata]],
        activeWeekStarts: [Int],
        currentWeekStart: Int
    ) -> HomeInsight? {
        let completedActive = activeWeekStarts.filter { $0 < currentWeekStart }
        guard completedActive.count >= 8 else { return nil }
        let currentWeeks = Array(completedActive.prefix(4))
        let precedingWeeks = Array(completedActive.dropFirst(4).prefix(4))
        let currentValue = currentWeeks.reduce(0) { total, week in
            total + (grouped[week] ?? []).reduce(0) { $0 + $1.distanceMeters }
        } / 4
        let previousValue = precedingWeeks.reduce(0) { total, week in
            total + (grouped[week] ?? []).reduce(0) { $0 + $1.distanceMeters }
        } / 4
        return comparison(
            currentValue: currentValue,
            comparisonValue: previousValue,
            current: HomeInsightPeriod(
                startEpochDay: currentWeeks.last ?? currentWeekStart,
                endEpochDay: (currentWeeks.first ?? currentWeekStart) + 6
            ),
            previous: HomeInsightPeriod(
                startEpochDay: precedingWeeks.last ?? currentWeekStart,
                endEpochDay: (precedingWeeks.first ?? currentWeekStart) + 6
            )
        )
    }

    private static func dominantPersona(
        rides: [HomeDashboardRideMetadata],
        activeWeekStarts: [Int],
        fallbackTimeZone: TimeZone
    ) -> HomeInsight? {
        let window = Array(activeWeekStarts.prefix(insightActiveWeeks))
        guard let windowStart = window.last, let windowEnd = window.first else { return nil }
        let candidates = rides.filter {
            window.contains(
                HomeCalendar.mondayEpochDay(
                    containing: localEpochDay($0, fallbackTimeZone: fallbackTimeZone)
                )
            )
        }
        guard candidates.count >= 3 else { return nil }
        let counts = Dictionary(grouping: candidates, by: \.persona).mapValues(\.count)
        guard let maximum = counts.values.max() else { return nil }
        let leaders = counts.filter { $0.value == maximum }.map(\.key)
        guard leaders.count == 1, let persona = leaders.first else { return nil }
        return .dominantPersona(
            persona: persona,
            personaCount: maximum,
            totalCount: candidates.count,
            windowStartEpochDay: windowStart,
            windowEndEpochDay: windowEnd + 6
        )
    }

    private static func comparison(
        currentValue: Double,
        comparisonValue: Double,
        current: HomeInsightPeriod,
        previous: HomeInsightPeriod
    ) -> HomeInsight? {
        guard comparisonValue > 0 else { return nil }
        let delta = ((currentValue - comparisonValue) / comparisonValue) * 100
        let direction: HomeInsightDirection
        if abs(delta) < stableDeadbandPercent {
            direction = .stable
        } else {
            direction = delta > 0 ? .higher : .lower
        }
        return .periodComparison(
            metric: .distance,
            direction: direction,
            currentPeriod: current,
            comparisonPeriod: previous,
            currentValue: currentValue,
            comparisonValue: comparisonValue,
            percentDelta: delta
        )
    }

    private static func displayStreak(activeWeeks: [Int], currentWeek: Int) -> Int {
        guard let newest = activeWeeks.first,
              newest == currentWeek || newest == currentWeek - 7 else { return 0 }
        var streak = 1
        var cursor = newest
        for week in activeWeeks.dropFirst() {
            guard week == cursor - 7 else { break }
            streak += 1
            cursor = week
        }
        return streak
    }

    private static func weeklyBucket(
        start: Int,
        rides: [HomeDashboardRideMetadata]
    ) -> HomeWeeklyBucket {
        HomeWeeklyBucket(
            weekStartEpochDay: start,
            activityCount: rides.count,
            distanceMeters: rides.reduce(0) { $0 + $1.distanceMeters },
            activeDurationMillis: rides.reduce(Int64(0)) { $0 + $1.activeDurationMillis },
            distanceByPersona: RidePersona.allCases.compactMap { persona in
                let personaRides = rides.filter { $0.persona == persona }
                guard !personaRides.isEmpty else { return nil }
                return HomePersonaDistance(
                    persona: persona,
                    distanceMeters: personaRides.reduce(0) { $0 + $1.distanceMeters }
                )
            }
        )
    }

    private static func localEpochDay(
        _ ride: HomeDashboardRideMetadata,
        fallbackTimeZone: TimeZone
    ) -> Int {
        let timeZone = ride.startZoneId.flatMap(TimeZone.init(identifier:)) ?? fallbackTimeZone
        return HomeCalendar.epochDay(for: ride.startedAt, timeZone: timeZone)
    }

    private static func personaOrder(_ persona: RidePersona) -> Int {
        RidePersona.allCases.firstIndex(of: persona) ?? Int.max
    }
}

nonisolated enum HomeCalendar {
    static func epochDay(for date: Date, timeZone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return daysFromCivil(
            year: components.year ?? 1970,
            month: components.month ?? 1,
            day: components.day ?? 1
        )
    }

    static func mondayEpochDay(containing epochDay: Int) -> Int {
        // 1970-01-01 was Thursday, three days after Monday.
        epochDay - floorMod(epochDay + 3, 7)
    }

    static func date(fromEpochDay epochDay: Int, timeZone: TimeZone = .current) -> Date {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let utcDate = Date(timeIntervalSince1970: TimeInterval(epochDay) * 86_400)
        let components = utc.dateComponents([.year, .month, .day], from: utcDate)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        return local.date(from: components) ?? utcDate
    }

    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        var adjustedYear = year
        adjustedYear -= month <= 2 ? 1 : 0
        let era = adjustedYear / 400
        let yearOfEra = adjustedYear - era * 400
        let adjustedMonth = month + (month > 2 ? -3 : 9)
        let dayOfYear = (153 * adjustedMonth + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    private static func floorMod(_ value: Int, _ divisor: Int) -> Int {
        let remainder = value % divisor
        return remainder >= 0 ? remainder : remainder + divisor
    }
}

nonisolated enum DashboardPersonaPreference {
    static let lastStartedKey = "home.last_started_persona"
    static let onboardingFallbackKey = "home.onboarding_persona"

    static func selected(defaults: UserDefaults = .standard) -> RidePersona {
        if let raw = defaults.string(forKey: lastStartedKey), let persona = RidePersona(rawValue: raw) {
            return persona
        }
        if let raw = defaults.string(forKey: onboardingFallbackKey), let persona = RidePersona(rawValue: raw) {
            return persona
        }
        return .auto
    }

    static func recordOnboardingFallback(
        _ persona: RidePersona,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(persona.rawValue, forKey: onboardingFallbackKey)
    }

    static func recordCommittedStart(
        _ persona: RidePersona,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(persona.rawValue, forKey: lastStartedKey)
    }
}

nonisolated struct HomeTelemetryEvent: Equatable, Sendable {
    let name: String
    let properties: [String: String]
}

nonisolated enum HomeTelemetryContract {
    static let allowedInsightTypes: Set<String> = [
        "return", "period_comparison", "dominant_persona", "early_journey_1", "early_journey_2"
    ]

    static func dashboardViewed(historyBucket: String) -> HomeTelemetryEvent {
        HomeTelemetryEvent(
            name: "home_dashboard_viewed",
            properties: ["history_bucket": historyBucket]
        )
    }

    static func startTapped(persona: RidePersona, method: String) -> HomeTelemetryEvent {
        HomeTelemetryEvent(
            name: "activity_start_cta_tapped",
            properties: ["persona": persona.rawValue, "method": method]
        )
    }

    static func insightShown(_ insight: HomeInsight) -> HomeTelemetryEvent? {
        guard allowedInsightTypes.contains(insight.analyticsValue) else { return nil }
        return HomeTelemetryEvent(
            name: "home_insight_shown",
            properties: ["insight_type": insight.analyticsValue]
        )
    }

    static func recentOpened(persona: RidePersona) -> HomeTelemetryEvent {
        HomeTelemetryEvent(
            name: "home_recent_activity_opened",
            properties: ["persona": persona.rawValue]
        )
    }

    static let groupMapOpened = HomeTelemetryEvent(
        name: "home_group_map_opened",
        properties: [:]
    )

    static let privacyForbiddenKeys: Set<String> = [
        "ride_id", "ride_title", "route", "latitude", "longitude", "timestamp",
        "name", "email", "account_id"
    ]
}
