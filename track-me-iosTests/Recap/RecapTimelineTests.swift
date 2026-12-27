import XCTest
@testable import track_me_ios

/// Expected numbers come from running the prototype's own `buildTimeline` maths
/// (`.ai/context/recap-video/prototype/index.html`) on the same km lists; Android's
/// `RecapTimelineTest` asserts the same values, so both apps cut the same video.
final class RecapTimelineTests: XCTestCase {
    private func trips(_ km: Double...) -> [RecapTimeline.TripInput] {
        km.enumerated().map { RecapTimeline.TripInput(km: $1, rank: $0) }
    }

    func testTenTripMonthMatchesThePrototypeWithTheLastOverviewDropped() {
        let plan = RecapTimeline.plan(trips(4.6, 141, 36.2, 54, 3, 324, 159, 246, 130, 3.7))
        XCTAssertEqual(plan.speedScale, 1, accuracy: 1e-9)
        XCTAssertEqual(plan.overviews.map(\.afterTripIndex), [2, 5])
        XCTAssertEqual(plan.outroStart, 43.561428, accuracy: 1e-6)
        XCTAssertEqual(plan.durationSeconds, 48.561428, accuracy: 1e-6)
        XCTAssertTrue(plan.countedOnly.isEmpty)
    }

    func testTwelveTripYearDropsEveryOverviewAndSpeedsUpToLandOn50s() {
        let plan = RecapTimeline.plan(trips(500, 400, 350, 300, 250, 200, 180, 160, 150, 140, 130, 120))
        XCTAssertTrue(plan.overviews.isEmpty)
        XCTAssertEqual(plan.speedScale, 0.860953, accuracy: 1e-6)
        XCTAssertEqual(plan.durationSeconds, 50, accuracy: 1e-6)
    }

    func testThreeTripWeekHasNoOverviewAfterItsLastTrip() {
        let plan = RecapTimeline.plan(trips(20, 5, 40))
        XCTAssertTrue(plan.overviews.isEmpty)
        XCTAssertEqual(plan.durationSeconds, 17.246699, accuracy: 1e-6)
    }

    func testFirstTripDrawsWithNoFlyInAndShortTripsAreCityCards() {
        let plan = RecapTimeline.plan(trips(20, 5))
        XCTAssertEqual(plan.trips[0].flyStart, RecapTimeline.introSeconds, accuracy: 1e-9)
        XCTAssertEqual(plan.trips[0].drawStart, plan.trips[0].flyStart, accuracy: 1e-9)
        let card = plan.trips[1]
        XCTAssertEqual(card.drawStart - card.flyStart, 0.9, accuracy: 1e-9)
        XCTAssertEqual(card.drawEnd - card.drawStart, 1.6, accuracy: 1e-9)
        XCTAssertEqual(card.holdEnd - card.drawEnd, 0.7, accuracy: 1e-9)
    }

    func testWhen55PercentSpeedIsNotEnoughOnlyTheTopTripsAreDrawn() {
        let plan = RecapTimeline.plan((0..<20).map { RecapTimeline.TripInput(km: 500, rank: $0) })
        XCTAssertEqual(plan.trips.count, 17)
        XCTAssertEqual(plan.countedOnly, [17, 18, 19])
        XCTAssertGreaterThanOrEqual(plan.speedScale, RecapTimeline.minSpeedScale)
        XCTAssertEqual(plan.durationSeconds, 50, accuracy: 1e-6)
    }

    func testDroppedTripsAreChosenByRankAndDrawnOnesKeepTheirOrder() {
        let plan = RecapTimeline.plan((0..<20).map { RecapTimeline.TripInput(km: 500, rank: 19 - $0) })
        XCTAssertEqual(plan.countedOnly, [0, 1, 2])
        XCTAssertEqual(plan.trips.map(\.tripIndex), Array(3..<20))
    }

    func testNoPlanIsEverLongerThan50s() {
        for n in 1...14 {
            let plan = RecapTimeline.plan((0..<n).map { RecapTimeline.TripInput(km: 1_000, rank: $0) })
            XCTAssertLessThanOrEqual(plan.durationSeconds, 50 + 1e-9, "n=\(n)")
        }
    }
}
