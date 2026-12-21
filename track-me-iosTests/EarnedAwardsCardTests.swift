import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `EarnedAwardsCardTest`. Needs the app bundle's string catalog,
/// so it runs in the hosted app tests.
final class EarnedAwardsCardTests: XCTestCase {

    private func award(_ type: AchievementType, _ value: Double, previousBest: Double? = nil, current: Bool = false) -> EarnedAchievement {
        EarnedAchievement(type: type, persona: .run, value: value, previousBest: previousBest, earnedAtEpochMillis: 1_000,
                          isCurrentRecord: current)
    }

    private func line(_ award: EarnedAchievement) -> AwardLine {
        AwardLine(award, unit: .metric, localeCode: "en") { _ in "21 Dec 2026" }
    }

    func testAStandingRecordSaysSoAndShowsWhatItBeat() {
        let shown = line(award(.longestDistance, 10_200, previousBest: 9_000, current: true))

        XCTAssertEqual(shown.title, "Longest distance")
        XCTAssertTrue(shown.value.hasSuffix(" km"))
        XCTAssertTrue(shown.previousBest?.hasPrefix("Previous best ") == true)
        XCTAssertEqual(shown.status, "Current record")
        XCTAssertTrue(shown.isCurrentRecord)
    }

    func testAFirst5KmOrABeatenRecordShowsTheDayItWasEarned() {
        let first = line(award(.first5K, 5_012))
        let beaten = line(award(.longestDistance, 9_000, previousBest: 8_000))

        XCTAssertNil(first.previousBest)
        XCTAssertEqual(first.status, "Earned 21 Dec 2026")
        XCTAssertEqual(beaten.status, "Earned 21 Dec 2026")
        XCTAssertFalse(beaten.isCurrentRecord)
    }

    func testTimesKeepTheirSeconds() {
        XCTAssertEqual(line(award(.fastest1K, 279_600)).value, "4:39")
        XCTAssertEqual(line(award(.longestMovingTime, 3_725_000)).value, "1:02:05")
        XCTAssertEqual(line(award(.fastest1K, 279_600, previousBest: 280_000)).previousBest, "Previous best 4:40")
    }
}
