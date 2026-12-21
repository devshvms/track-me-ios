import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `ShareCardAwardsTest`. Needs the app bundle's string catalog, so it
/// runs in the hosted app tests.
final class ShareCardAwardsTests: XCTestCase {

    private func award(_ type: AchievementType, _ value: Double, previousBest: Double? = nil) -> EarnedAchievement {
        EarnedAchievement(type: type, persona: .run, value: value, previousBest: previousBest, earnedAtEpochMillis: 1_000,
                          isCurrentRecord: previousBest != nil)
    }

    func testABadgeCarriesTheSameNameValueAndUnitAsRideDetails() {
        let badges = ShareCardAwards.badges(
            [award(.first10K, 10_200), award(.fastest1K, 279_600, previousBest: 292_000)],
            unit: .metric, localeCode: "en"
        )

        XCTAssertEqual(badges, [
            ShareCardBadge(key: "first_10k", headline: "First 10 km", subline: nil),
            ShareCardBadge(key: "fastest_1k", headline: "Fastest 1 km · 4:39", subline: "Previous best 4:52"),
        ])
        let line = AwardLine(award(.fastest1K, 279_600, previousBest: 292_000), unit: .metric, localeCode: "en") { _ in "" }
        XCTAssertEqual(badges[1].headline, "\(line.title) · \(line.value)")
        XCTAssertEqual(badges[1].subline, line.previousBest)
    }

    func testEventsCarryTheAwardTypeOnlyAndNothingForAKeyThatIsNotAnAward() {
        XCTAssertEqual(TelemetryManager.achievementProperties(type: .fastest5K) as? [String: String], ["type": "fastest_5k"])
        XCTAssertEqual(TelemetryManager.achievementAddedToCardProperties(badgeKey: "first_5k") as? [String: String], ["type": "first_5k"])
        XCTAssertNil(TelemetryManager.achievementAddedToCardProperties(badgeKey: "distance_pr"))
        XCTAssertNil(TelemetryManager.achievementAddedToCardProperties(badgeKey: nil))
    }
}
