import Foundation
import XCTest
@testable import track_me_ios

@MainActor
final class ShareCardFactsBuilderTests: XCTestCase {
    private func ride(fixes: Int) -> Ride {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let ride = Ride(startTime: start, title: "Morning walk")
        ride.persona = "WALK"
        ride.endTime = start.addingTimeInterval(1_200)
        ride.movingDurationMillis = 900_000
        ride.distanceMeters = 3_000
        ride.avgSpeedMps = 3
        ride.points = (0..<fixes).map { index in
            GPSPoint(latitude: 12 + Double(index) * 0.000_25, longitude: 77, altitude: 30,
                     accuracy: 3, speed: 3, timestamp: start.addingTimeInterval(Double(index) * 8))
        }
        return ride
    }

    func testFactsMatchSummaryAndTrimBothRouteEnds() throws {
        let ride = ride(fixes: 121)
        let facts = ShareCardFactsBuilder.build(ride: ride, awards: [], unit: .metric) { _ in "Mon 21 Dec" }
        XCTAssertEqual(facts.title, "Morning walk")
        XCTAssertEqual(facts.figures[.distance]?.value, UnitFormatter.distance(meters: 3_000, unit: .metric))
        XCTAssertEqual(facts.figures[.movingTime]?.value, "15:00")
        XCTAssertEqual(facts.figures[.elapsedTime]?.value, "20:00")
        XCTAssertEqual(facts.figures[.effort]?.value, UnitFormatter.pace(mps: 3, unit: .metric))
        XCTAssertEqual(facts.splits.count, facts.splitRows.count)
        let route = try XCTUnwrap(facts.route)
        let first = try XCTUnwrap(route.runs.first?.first)
        let last = try XCTUnwrap(route.runs.last?.last)
        XCTAssertTrue(route.endsTrimmed)
        XCTAssertGreaterThan(first.latitude, 12.0017)
        XCTAssertLessThan(last.latitude, 12.0283)
    }

    func testShortRouteDoesNotExposeGeometryOrTripLink() {
        let facts = ShareCardFactsBuilder.build(ride: ride(fixes: 8), awards: [], unit: .metric) { _ in "" }
        let content = ShareCardContent(facts: facts, choices: ShareCardChoices())
        XCTAssertNil(content.route)
        XCTAssertEqual(content.link, ShareCardLink.make(rideLink: nil))
    }

    func testCardDurationsUseTheShortForm() {
        XCTAssertEqual(ShareCardFactsBuilder.clock(2_986), "49:46")
        XCTAssertEqual(ShareCardFactsBuilder.clock(6_312), "1:45:12")
        XCTAssertEqual(ShareCardFactsBuilder.clock(0), "0:00")
    }

    /// SCOPE §4 "iOS E2E findings" 1: cards use Android's short effort labels. The app's own
    /// "Average Speed" is "Durchschnittsgeschwindigkeit" in German, which the card cut to "…geschwindig…".
    func testEffortLabelUsesTheShortCardLabelsInEveryLanguage() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: "appLanguage")
        defer {
            if let saved { defaults.set(saved, forKey: "appLanguage") } else { defaults.removeObject(forKey: "appLanguage") }
        }
        func effortLabel(_ persona: String, _ language: String) -> String? {
            defaults.set(language, forKey: "appLanguage")
            let ride = ride(fixes: 8)
            ride.persona = persona
            return ShareCardFactsBuilder.build(ride: ride, awards: [], unit: .metric) { _ in "" }.figures[.effort]?.label
        }
        XCTAssertEqual(effortLabel("CYCLING", "en"), "Avg Speed")
        XCTAssertEqual(effortLabel("CYCLING", "de"), "Ø Geschw.")
        XCTAssertEqual(effortLabel("CYCLING", "fr"), "Vit. Moy")
        XCTAssertEqual(effortLabel("WALK", "en"), "Avg Pace")
        XCTAssertEqual(effortLabel("WALK", "de"), "Ø Tempo")
        XCTAssertEqual(effortLabel("WALK", "hi"), "औसत गति-दर")
    }

    func testLongestDistanceNamesTheActivityOnTheCard() {
        func award(_ persona: RidePersona) -> EarnedAchievement {
            EarnedAchievement(type: .longestDistance, persona: persona, value: 8_200, previousBest: 7_600,
                              earnedAtEpochMillis: 1_000, isCurrentRecord: true)
        }
        XCTAssertEqual(ShareCardAwards.cardName(award(.run), localeCode: "en"), "Longest run")
        XCTAssertEqual(ShareCardAwards.cardName(award(.walk), localeCode: "en"), "Longest walk")
        XCTAssertEqual(ShareCardAwards.cardName(award(.run), localeCode: "de"), "Längster Lauf")
        XCTAssertTrue(ShareCardAwards.badges([award(.run)], unit: .metric, localeCode: "en")[0].headline.hasPrefix("Longest run · "))
    }
}
