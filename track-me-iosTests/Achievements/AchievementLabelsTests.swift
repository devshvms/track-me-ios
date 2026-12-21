import XCTest
@testable import track_me_ios

/// TASK-422: the twin of Android's `AchievementLabelsTest`. Needs the app bundle's string catalog,
/// so it runs in the hosted app tests.
final class AchievementLabelsTests: XCTestCase {

    private let shipped = ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"]

    func testEveryAwardHasItsOwnNameInEveryLanguage() {
        for code in shipped {
            let names = AchievementType.allCases.map { $0.title(localeCode: code) }
            XCTAssertFalse(names.contains(where: \.isEmpty), code)
            XCTAssertEqual(Set(names).count, names.count, code)
        }
        XCTAssertNotEqual(AchievementType.first5K.title(localeCode: "de"), AchievementType.first5K.title(localeCode: "en"))
    }

    func testOnlyRunsAndWalksGetTheEarnedHeading() {
        XCTAssertEqual(RidePersona.run.earnedOnThisActivity(localeCode: "en"), "Earned on this run")
        XCTAssertEqual(RidePersona.walk.earnedOnThisActivity(localeCode: "en"), "Earned on this walk")
        XCTAssertNil(RidePersona.cycling.earnedOnThisActivity(localeCode: "en"))
    }
}
