import Foundation

/// One chosen trip, ready for the recap: its route, its places and its labels. The twin of
/// Android #87's `RecapItemUi` (7a76cde).
struct RecapPreparedTrip {
    let candidate: RecapTripCandidate
    let importanceRank: Int
    let route: RecapRoute
    let places: RecapRoutePlaceInfo
    /// "Wed 2 Dec", in the app's language.
    let dateLabel: String
    /// The destination city, or the date when the lookup failed (§13: never "Unknown").
    let destinationLabel: String
    /// "Wed 2 Dec · Cycling".
    let hudLine: String
}

/// Builds each chosen trip's labels and the composer's `RecapTrip`, as Android #87's
/// `RecapVideoPipeline` does.
@MainActor
enum RecapItemBuilder {
    /// §13: "Auto is chosen by speed". Android's thresholds; with no usable speed, Cycling.
    nonisolated static func resolvePersona(_ persona: RidePersona, averageSpeedMps: Double?) -> RidePersona {
        guard persona == .auto else { return persona }
        guard let speed = averageSpeedMps, speed.isFinite, speed > 0 else { return .cycling }
        switch speed * 3.6 {
        case ..<7: return .walk
        case ..<15: return .run
        case ..<30: return .cycling
        case ..<55: return .bikeDrive
        default: return .carDrive
        }
    }

    static func dateLabel(_ date: Date, localeCode: String, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: localeCode)
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date)
    }

    static func prepared(_ trip: RecapSelection.Trip, route: RecapRoute, places: RecapRoutePlaceInfo,
                         localeCode: String, calendar: Calendar = .current) -> RecapPreparedTrip {
        let date = dateLabel(trip.candidate.startedAt, localeCode: localeCode, calendar: calendar)
        let persona = LocalizationHelper.localized(trip.candidate.persona.displayName, localeCode: localeCode)
        return RecapPreparedTrip(candidate: trip.candidate, importanceRank: trip.importanceRank, route: route,
                                 places: places, dateLabel: date,
                                 destinationLabel: places.destinationCity ?? date,
                                 hudLine: "\(date) · \(persona)")
    }

    /// What the composer draws for one trip. Under 15 km it's a route card at its city (§13).
    static func recapTrip(_ item: RecapPreparedTrip, unit: UnitSystem) -> RecapTrip {
        let km = item.candidate.distanceMeters / 1_000
        var trip = RecapTrip(km: unit == .imperial ? km * 0.621371 : km,
                             persona: item.candidate.persona,
                             destination: item.destinationLabel,
                             hudLine: item.hudLine)
        trip.gapSegments = item.route.flattened.gapSegments
        trip.countryFlag = item.places.primaryFlag
        trip.countryName = item.places.primaryName
        trip.isRouteCard = km < RecapTimeline.ownDrawMinKm
        trip.cardShape = trip.isRouteCard ? item.route.cardShape : nil
        return trip
    }

    /// The outro's counts, as Android: cities are the distinct destinations that came from a
    /// lookup (not a date); countries are every country the included trips touched.
    static func placeCounts(_ items: [RecapPreparedTrip]) -> (cities: Int, countries: Int) {
        let cities = Set(items.filter { $0.destinationLabel != $0.dateLabel }.map(\.destinationLabel))
        let countries = Set(items.flatMap { item -> [String] in
            item.places.visitedCountryCodes.isEmpty ? [item.places.primaryCountryCode].compactMap { $0 } : item.places.visitedCountryCodes
        })
        return (cities.count, countries.count)
    }
}
