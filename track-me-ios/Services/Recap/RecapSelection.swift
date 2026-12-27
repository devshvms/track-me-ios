import Foundation

// TASK-465 (SCOPE_1.9.8 §13): which recap is ready, and which trips go in. Pure, so it's tested
// without a store. Trip choice follows Android's RecapTripSelector (Android #87) for parity.

nonisolated enum RecapPeriod: String, CaseIterable, Sendable {
    case week, month, year

    /// Caps: week 7 trips, month 10, year 12 (§13). The rest count in the totals.
    var maxTrips: Int {
        switch self {
        case .week: return 7
        case .month: return 10
        case .year: return 12
        }
    }

    /// The share link's `utm_campaign` (§13).
    var utmCampaign: String { "recap_\(rawValue)" }
}

/// One recap's dates: `start` inclusive, `end` exclusive, in local time.
nonisolated struct RecapWindow: Equatable, Sendable {
    let period: RecapPeriod
    /// "2026-W52", "2026-12" or "2026": names the recap in telemetry-free local state.
    let key: String
    let start: Date
    let end: Date

    func contains(_ date: Date) -> Bool { date >= start && date < end }
}

nonisolated enum RecapWindows {
    /// The launch year: "My 2026" shows from launch until 31 Jan (§13).
    static let launchYear = 2026
    /// The week's recap is ready Monday 09:00 local (§13).
    static let weekReadyHour = 9

    /// The newest recap of `period` that is ready at `now`, or nil (the year recap is seasonal).
    /// - Week: the last full Mon–Sun week, from the following Monday 09:00.
    /// - Month: the last full month, from the 1st.
    /// - Year: from 31 Dec until 31 Jan, and all of December in the launch year.
    static func latestReady(_ period: RecapPeriod, now: Date, calendar base: Calendar = .current) -> RecapWindow? {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = base.timeZone
        calendar.locale = base.locale
        switch period {
        case .week:
            guard let thisMonday = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
                  let readyAt = calendar.date(byAdding: .hour, value: weekReadyHour, to: thisMonday) else { return nil }
            let weeksBack = now >= readyAt ? -1 : -2
            guard let monday = calendar.date(byAdding: .weekOfYear, value: weeksBack, to: thisMonday) else { return nil }
            return week(startingOn: monday, calendar: calendar)
        case .month:
            guard let thisMonth = calendar.dateInterval(of: .month, for: now)?.start,
                  let first = calendar.date(byAdding: .month, value: -1, to: thisMonth) else { return nil }
            return month(startingOn: first, calendar: calendar)
        case .year:
            let parts = calendar.dateComponents([.year, .month, .day], from: now)
            guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
            let target: Int?
            if month == 1 {
                target = year - 1
            } else if month == 12 && (day == 31 || year == launchYear) {
                target = year
            } else {
                target = nil
            }
            return target.flatMap { self.year($0, calendar: calendar) }
        }
    }

    static func week(startingOn monday: Date, calendar: Calendar) -> RecapWindow? {
        guard let end = calendar.date(byAdding: .weekOfYear, value: 1, to: monday) else { return nil }
        let parts = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: monday)
        let key = String(format: "%04d-W%02d", parts.yearForWeekOfYear ?? 0, parts.weekOfYear ?? 0)
        return RecapWindow(period: .week, key: key, start: monday, end: end)
    }

    static func month(startingOn first: Date, calendar: Calendar) -> RecapWindow? {
        guard let end = calendar.date(byAdding: .month, value: 1, to: first) else { return nil }
        let parts = calendar.dateComponents([.year, .month], from: first)
        let key = String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        return RecapWindow(period: .month, key: key, start: first, end: end)
    }

    static func year(_ year: Int, calendar: Calendar) -> RecapWindow? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        return RecapWindow(period: .year, key: String(year), start: start, end: end)
    }
}

/// A trip in History, as the recap needs it.
nonisolated struct RecapTripCandidate: Equatable, Sendable {
    let id: UUID
    let startedAt: Date
    let distanceMeters: Double
    let persona: RidePersona
}

nonisolated struct RecapSelection: Equatable, Sendable {
    struct Trip: Equatable, Sendable {
        let candidate: RecapTripCandidate
        /// 0 = the most important, kept longest when time runs short (§13).
        let importanceRank: Int
    }

    let window: RecapWindow
    /// Chronological.
    let trips: [Trip]
    let totalTrips: Int
    let totalMeters: Double
    /// "+3 more trips".
    let omittedTrips: Int
    let personaCounts: [RidePersona: Int]
    /// Below 2 trips or 5 km there's no video, only a short line that never shames (§13).
    let isEligible: Bool
}

nonisolated enum RecapTripSelector {
    static let minTrips = 2
    static let minMeters: Double = 5_000

    /// "Choose the longest and the most varied": the longest trip of each persona first, then the
    /// longest of the rest, up to the period's cap.
    static func select(window: RecapWindow, candidates: [RecapTripCandidate]) -> RecapSelection {
        let inWindow = candidates.filter { window.contains($0.startedAt) && $0.distanceMeters > 0 }
        let totalMeters = inWindow.reduce(0) { $0 + $1.distanceMeters }
        let personaCounts = Dictionary(inWindow.map { ($0.persona, 1) }, uniquingKeysWith: +)
        let eligible = inWindow.count >= minTrips && totalMeters >= minMeters
        guard eligible else {
            return RecapSelection(window: window, trips: [], totalTrips: inWindow.count, totalMeters: totalMeters,
                                  omittedTrips: inWindow.count, personaCounts: personaCounts, isEligible: false)
        }

        let cap = window.period.maxTrips
        let longestFirst = inWindow.sorted {
            $0.distanceMeters != $1.distanceMeters ? $0.distanceMeters > $1.distanceMeters : $0.startedAt < $1.startedAt
        }
        var leaders: [RecapTripCandidate] = []
        var seen = Set<RidePersona>()
        for trip in longestFirst where seen.insert(trip.persona).inserted {
            leaders.append(trip)
        }
        var chosen: [UUID] = []
        for trip in leaders + longestFirst where chosen.count < cap && !chosen.contains(trip.id) {
            chosen.append(trip.id)
        }
        let leaderIds = Set(leaders.map(\.id))
        let ranked = longestFirst.filter { chosen.contains($0.id) }.sorted {
            let a = leaderIds.contains($0.id), b = leaderIds.contains($1.id)
            if a != b { return a }
            return $0.distanceMeters != $1.distanceMeters ? $0.distanceMeters > $1.distanceMeters : $0.startedAt < $1.startedAt
        }
        let rank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1.id, $0) })
        let trips = inWindow.filter { chosen.contains($0.id) }
            .sorted { $0.startedAt < $1.startedAt }
            .map { RecapSelection.Trip(candidate: $0, importanceRank: rank[$0.id] ?? 0) }
        return RecapSelection(window: window, trips: trips, totalTrips: inWindow.count, totalMeters: totalMeters,
                              omittedTrips: max(0, inWindow.count - trips.count), personaCounts: personaCounts,
                              isEligible: true)
    }
}
