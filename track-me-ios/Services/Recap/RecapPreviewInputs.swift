import CoreLocation
import Foundation

/// What the composer and the keyframes need for the ticked trips, as Android #87's
/// `buildPlanAndTrips` and `summarize`: the trips the rider left ticked, in order, planned from
/// their distances and importance; the totals minus the unticked ones, with "+N more trips"
/// counting the trips the plan only counts; and each trip's route for the map shots.
struct RecapPreviewInputs {
    let plan: RecapTimeline.Plan
    let trips: [RecapTrip]
    let text: RecapText
    let summary: RecapHistoryEntry.Summary
    /// `routes[i]` is `trips[i]`'s cleaned route, for `RecapKeyframeBuilder`.
    let routes: [[CLLocationCoordinate2D]]

    /// Nil when no trip is ticked: there is nothing to play.
    @MainActor
    static func make(prepared: [RecapPreparedTrip], selection: RecapSelection, included: Set<UUID>,
                     unit: UnitSystem, localeCode: String, calendar: Calendar = .current) -> RecapPreviewInputs? {
        let active = prepared.filter { included.contains($0.candidate.id) }
        guard !active.isEmpty else { return nil }
        let plan = RecapTimeline.plan(active.map {
            RecapTimeline.TripInput(km: $0.candidate.distanceMeters / 1_000, rank: $0.importanceRank)
        })
        let summary = RecapHistoryEntry.summary(selection, included: included, timelineCountedOnly: plan.countedOnly.count)
        let places = RecapItemBuilder.placeCounts(active)
        let text = RecapTextBuilder.text(window: selection.window, summary: summary, cities: places.cities,
                                         countries: places.countries, unit: unit, localeCode: localeCode, calendar: calendar)
        return RecapPreviewInputs(plan: plan,
                                  trips: active.map { RecapItemBuilder.recapTrip($0, unit: unit) },
                                  text: text,
                                  summary: summary,
                                  routes: active.map { $0.route.flattened.points })
    }
}
