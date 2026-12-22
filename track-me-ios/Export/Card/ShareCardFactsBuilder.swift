import Foundation

/// Supplies the same facts to every Share Studio composition.
@MainActor
enum ShareCardFactsBuilder {
    static func build(
        ride: Ride,
        awards: [EarnedAchievement],
        unit: UnitSystem,
        formatDate: (Date) -> String
    ) -> ShareCardFacts {
        let aggregate = ride.aggregateSnapshot
        let imperial = unit == .imperial
        let usesPace = ride.ridePersona == .walk || ride.ridePersona == .run
        let points = ExportTemplateBuilder.sortedPoints(ride)
        let values = ExportTemplateBuilder.values(points)
        let splits = TemplateAnalytics.splits(values, imperial: imperial)
        let bars = TemplateAnalytics.splitBars(splits)
        func label(_ key: String) -> String { LocalizationHelper.localized(key) }
        func effort(_ speed: Double) -> String {
            usesPace ? UnitFormatter.pace(mps: speed, unit: unit) : UnitFormatter.speed(mps: speed, unit: unit)
        }

        var figures: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(
                label: label("Distance"), value: UnitFormatter.distance(meters: aggregate.distanceMeters, unit: unit)
            )
        ]
        if aggregate.movingDurationMillis > 0 {
            figures[.movingTime] = ShareCardFigure(
                label: label("Duration"), value: clock(Int(aggregate.movingDurationMillis / 1_000))
            )
        }
        if aggregate.avgSpeedMps > 0 {
            figures[.effort] = ShareCardFigure(
                label: label(usesPace ? "Card Avg Pace" : "Card Avg Speed"), value: effort(aggregate.avgSpeedMps)
            )
        }
        if let elapsed = RideDurations.totalElapsedSeconds(for: ride) {
            figures[.elapsedTime] = ShareCardFigure(label: label("Total"), value: clock(Int(elapsed)))
        }
        if let gain = aggregate.elevationGainMeters {
            figures[.elevationGain] = ShareCardFigure(
                label: label("Elevation Gain"), value: UnitFormatter.elevation(meters: gain, unit: unit)
            )
        }
        if let fastest = TemplateAnalytics.fastest(splits) {
            figures[.fastestSplit] = ShareCardFigure(
                label: label(imperial ? "Fastest mile" : "Fastest km"), value: effort(fastest.averageSpeedMps)
            )
        }

        let rows: [ShareCardSplitRow] = bars.isEmpty ? [] : splits.filter { $0.averageSpeedMps > 0 }.map { split in
            let title = split.isPartial
                ? UnitFormatter.distance(meters: split.distanceMeters, unit: unit)
                : "\(UnitFormatter.distanceUnitLabel(unit)) \(split.index)"
            return ShareCardSplitRow(label: title, value: clock(Int(split.movingMillis / 1_000)))
        }
        return ShareCardFacts(
            title: ride.title ?? label("Ride Details"),
            figures: figures,
            route: trimmedRoute(points, values: values, persona: ride.ridePersona, imperial: imperial),
            placeStart: ride.placeLabelStart,
            placeFinish: ride.placeLabelEnd,
            dateLine: formatDate(ride.startTime),
            badges: ShareCardAwards.badges(awards, unit: unit),
            riderCondition: nil,
            elevation: TemplateAnalytics.elevationProfile(values, storedGainMeters: aggregate.elevationGainMeters),
            splits: bars,
            splitRows: rows,
            rideLink: ReplayDeepLink.forRide(ride)
        )
    }

    private static func trimmedRoute(
        _ points: [GPSPoint], values: [TemplatePoint], persona: RidePersona, imperial: Bool
    ) -> ShareCardRoute? {
        let trimmed = ExportPreviewView.renderResult(points, privacyTrim: true)
        guard !trimmed.hiddenTooShortToTrim else { return nil }
        let runs = RideGaps.recordedRuns(trimmed.points, persona: persona)
        guard runs.contains(where: { $0.count > 1 }) else { return nil }
        let coordinate = ExportTemplateBuilder.drawnCoordinate
        let joins: [[TemplateCoordinate]] = zip(runs, runs.dropFirst()).compactMap { previous, next in
            guard let tail = previous.last, let head = next.first else { return nil }
            return [coordinate(tail), coordinate(head)]
        }
        return ShareCardRoute(
            runs: runs.map { $0.map(coordinate) },
            joins: joins,
            runIntensities: runs.map { TemplateAnalytics.paceIntensities(ExportTemplateBuilder.values($0)) },
            fastestSegment: TemplateAnalytics.fastestSplitSegment(
                values, imperial: imperial, drawn: ExportTemplateBuilder.values(trimmed.points)
            ),
            endsTrimmed: true
        )
    }

    /// A card's durations (SCOPE_1.9.6 §4): `49:46` under an hour, `1:45:12` from an hour. Ride Details
    /// keeps `HH:MM:SS`; this is the card exception to EXPORT_SHARE_CONTRACTS §2.
    static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3_600
        let minutes = total / 60 % 60
        let remainder = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
        return String(format: "%d:%02d", minutes, remainder)
    }
}
