import Foundation

/// History's recap entry (SCOPE_1.9.8 §13, Entry points): since build 142 a film icon in its top bar,
/// not a card in the list (Product 28 Dec, as Android #121).
nonisolated enum RecapHistoryEntry {
    /// History opens the recap on Month, as Android does. The sheet's picker changes it.
    static let openingPeriod: RecapPeriod = .month

    /// Shown with `rx_recap` on, outside selection mode, when the list has trips.
    static func showsCard(flagOn: Bool, selecting: Bool, hasTrips: Bool) -> Bool {
        flagOn && !selecting && hasTrips
    }

    /// Only the rider's own trips count: no sample rides, nothing waiting to be deleted. An Auto
    /// trip takes its activity from its average speed, as on Android, so the choice of trips and
    /// the activity counts see walks and rides, not "Auto".
    static func candidate(id: UUID, startedAt: Date, distanceMeters: Double, persona: RidePersona,
                          averageSpeedMps: Double? = nil, isSample: Bool, pendingDelete: Bool) -> RecapTripCandidate? {
        guard !isSample, !pendingDelete else { return nil }
        return RecapTripCandidate(id: id, startedAt: startedAt, distanceMeters: distanceMeters,
                                  persona: RecapItemBuilder.resolvePersona(persona, averageSpeedMps: averageSpeedMps))
    }

    /// The newest ready recap of `period` and its trips; nil when none is ready (the year is seasonal).
    static func selection(_ period: RecapPeriod, now: Date, candidates: [RecapTripCandidate],
                          calendar: Calendar = .current) -> RecapSelection? {
        RecapWindows.latestReady(period, now: now, calendar: calendar)
            .map { RecapTripSelector.select(window: $0, candidates: candidates) }
    }

    /// The periods the sheet's picker offers at `now`, in order.
    static func availablePeriods(now: Date, calendar: Calendar = .current) -> [RecapPeriod] {
        RecapPeriod.allCases.filter { RecapWindows.latestReady($0, now: now, calendar: calendar) != nil }
    }

    /// The preview's totals once the rider unticks trips under "Trips included", as Android #87's
    /// `RecapVideoPipeline.summarize`: every trip in the period minus the unticked ones, persona
    /// counts too. "+N more trips" adds the trips the timeline only counts.
    struct Summary: Equatable, Sendable {
        let tripCount: Int
        let totalMeters: Double
        let omittedTrips: Int
        let personaCounts: [RidePersona: Int]
    }

    static func summary(_ selection: RecapSelection, included: Set<UUID>, timelineCountedOnly: Int = 0) -> Summary {
        let excluded = selection.trips.map(\.candidate).filter { !included.contains($0.id) }
        var personaCounts = selection.personaCounts
        for trip in excluded {
            let next = (personaCounts[trip.persona] ?? 0) - 1
            personaCounts[trip.persona] = next > 0 ? next : nil
        }
        return Summary(tripCount: max(0, selection.totalTrips - excluded.count),
                       totalMeters: max(0, selection.totalMeters - excluded.reduce(0) { $0 + $1.distanceMeters }),
                       omittedTrips: selection.omittedTrips + timelineCountedOnly,
                       personaCounts: personaCounts)
    }

    /// "Trips included" shows once there is a choice to make: more than one chosen trip.
    static func showsTripChoices(_ selection: RecapSelection) -> Bool { selection.trips.count > 1 }

    /// The last ticked trip can't be unticked, as on Android.
    static func canToggle(_ id: UUID, included: Set<UUID>) -> Bool { !included.contains(id) || included.count > 1 }

    /// Every chosen trip, ticked: where the preview starts, and where a new period starts again.
    static func allIncluded(_ selection: RecapSelection?) -> Set<UUID> {
        Set(selection?.trips.map(\.candidate.id) ?? [])
    }

    /// "Week", "Month" or "My 2026". Main-actor, like `RecapStrings`.
    @MainActor static func periodLabel(_ window: RecapWindow, localeCode: String? = nil) -> String {
        switch window.period {
        case .week: return RecapStrings.text("recapPeriodWeek", localeCode: localeCode) ?? "Week"
        case .month: return RecapStrings.text("recapPeriodMonth", localeCode: localeCode) ?? "Month"
        case .year:
            let year = Int(window.key) ?? RecapWindows.launchYear
            return RecapStrings.format("recapPeriodYear", localeCode: localeCode, year) ?? "My \(year)"
        }
    }
}
