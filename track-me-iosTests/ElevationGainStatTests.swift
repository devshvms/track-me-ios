import XCTest
@testable import track_me_ios

/// TASK-444 (SCOPE_1.9.7 D8): elevation gain reads "—", not "0 m", when a ride has no altitude
/// data, by the same test that hides the chart's altitude line; the legend says "Elevation".
final class ElevationGainStatTests: XCTestCase {

    func testARideWhoseEveryAltitudeIsZeroHasNoAltitudeData() {
        XCTAssertFalse(ElevationGainStat.hasAltitudeData([0, 0, 0, 0]))
        XCTAssertFalse(ElevationGainStat.hasAltitudeData([Double]()))
    }

    func testOneRealAltitudeIsEnough() {
        XCTAssertTrue(ElevationGainStat.hasAltitudeData([0, 0, 212.4, 0]))
        XCTAssertTrue(ElevationGainStat.hasAltitudeData([-3.0]), "below sea level is still altitude")
    }

    func testTheFigureShowsUntilThePointsAreRead() {
        XCTAssertTrue(ElevationGainStat.showsFigure(hasAltitudeData: nil))
        XCTAssertTrue(ElevationGainStat.showsFigure(hasAltitudeData: true))
        XCTAssertFalse(ElevationGainStat.showsFigure(hasAltitudeData: false))
        XCTAssertEqual(ElevationGainStat.unavailableText, "—")
    }

    /// The stat and the chart answer from one test, so "—" and a missing altitude line agree.
    func testTheChartUsesTheSameTest() {
        let flat = RideChartReadModel.build(
            samples: (0..<20).map { sample($0, altitude: 0) },
            rideStartMillis: 0
        )
        XCTAssertFalse(flat.hasAltitudeData)
        let hilly = RideChartReadModel.build(
            samples: (0..<20).map { sample($0, altitude: Double($0)) },
            rideStartMillis: 0
        )
        XCTAssertTrue(hilly.hasAltitudeData)
    }

    private func sample(_ i: Int, altitude: Double) -> RideChartSample {
        RideChartSample(
            rawIndex: i, timestampMillis: Int64(i) * 1_000, speedMps: 5, altitudeMeters: altitude,
            cumulativeDistanceMeters: Double(i) * 5, pauseKind: .none
        )
    }

    func testTheLegendSaysElevation() {
        XCTAssertEqual(CombinedMetricLineChart.altitudeSeriesName, LocalizationHelper.localized("Chart Elevation"))
        XCTAssertEqual(LocalizationHelper.localized("Chart Elevation", localeCode: "en"), "Elevation")
    }

    /// TASK-449 (Product, 23 Dec): the German legend is "Höhe"; "Höhenmeter" stays for the gain.
    func testTheGermanLegendIsHoeheAndTheGainLabelIsUnchanged() {
        XCTAssertEqual(LocalizationHelper.localized("Chart Elevation", localeCode: "de"), "Höhe")
        XCTAssertEqual(LocalizationHelper.localized("Elevation", localeCode: "de"), "Höhenmeter")
    }

    /// TASK-449: the map's start marker is a noun with its own key; the verb "Start" has none.
    func testTheStartMarkerIsTranslatedAsANoun() {
        XCTAssertEqual(LocalizationHelper.localized("Map Start", localeCode: "en"), "Start")
        XCTAssertEqual(LocalizationHelper.localized("Map Start", localeCode: "fr"), "Départ")
        XCTAssertEqual(LocalizationHelper.localized("Map Start", localeCode: "es"), "Inicio")
        XCTAssertEqual(LocalizationHelper.localized("Map Start", localeCode: "zh-Hans"), "起点")
    }
}
