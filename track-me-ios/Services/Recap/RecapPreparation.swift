import CoreLocation
import Foundation

/// Turns a recap's chosen trips into prepared trips, in order: each trip's points become a
/// cleaned route (`RecapRouteProcessor`), the route gets its places and border crossings
/// (`RecapRoutePlaces`), and the trip its labels (`RecapItemBuilder`). As Android #87's
/// `loadPeriod`. The point loader and the place lookup are passed in: SwiftData and
/// `RecapPlaceResolver` in the app, stand-ins in tests.
///
/// Runs on the main actor today, like `RecapRouteProcessor`; it moves off before the export's
/// budget check if a long year recap shows a hitch.
@MainActor
enum RecapPreparation {
    static func prepare(_ selection: RecapSelection,
                        points: (UUID) async -> [GPSPoint],
                        place: (CLLocationCoordinate2D) async -> RecapPlace,
                        localeCode: String,
                        calendar: Calendar = .current) async -> [RecapPreparedTrip] {
        var prepared: [RecapPreparedTrip] = []
        for trip in selection.trips {
            if Task.isCancelled { break }
            let route = RecapRouteProcessor.process(await points(trip.candidate.id), persona: trip.candidate.persona)
            // Names come from the trimmed route; a trip too short to trim falls back to its rounded ends.
            let coordinates = route.isDrawable ? route.flattened.points : [route.placeStart, route.placeEnd].compactMap { $0 }
            let ownDraw = trip.candidate.distanceMeters >= RecapTimeline.ownDrawMinKm * 1_000
            let places = await RecapRoutePlaces.resolve(coordinates, checkMidpoint: ownDraw, place: place)
            prepared.append(RecapItemBuilder.prepared(trip, route: route, places: places, localeCode: localeCode, calendar: calendar))
        }
        return prepared
    }
}
