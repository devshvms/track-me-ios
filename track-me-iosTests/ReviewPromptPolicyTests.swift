import XCTest
@testable import track_me_ios

/// Unit tests for the pure B4 `ReviewPromptPolicy` (iOS). Mirrors the Android policy test.
final class ReviewPromptPolicyTests: XCTestCase {

    private let now: Int64 = 1_700_000_000_000
    private let day: Int64 = 24 * 60 * 60 * 1000

    func testThresholdIsTwoGoodRides() {
        // TASK-450: asked after the second good ride, not the third.
        XCTAssertEqual(ReviewPromptPolicy.minGoodRides, 2)
    }

    func testEligibleAtTwoGoodRidesNeverPromptedNewVersion() {
        XCTAssertTrue(ReviewPromptPolicy.isEligible(
            goodRideCount: 2, lastPromptedAtMillis: 0, lastPromptedVersion: nil,
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testNotEligibleAfterOneGoodRide() {
        XCTAssertFalse(ReviewPromptPolicy.isEligible(
            goodRideCount: 1, lastPromptedAtMillis: 0, lastPromptedVersion: nil,
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testNotEligibleWithNoGoodRides() {
        XCTAssertFalse(ReviewPromptPolicy.isEligible(
            goodRideCount: 0, lastPromptedAtMillis: 0, lastPromptedVersion: nil,
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testNotEligibleSameVersionAlreadyAsked() {
        XCTAssertFalse(ReviewPromptPolicy.isEligible(
            goodRideCount: 10, lastPromptedAtMillis: now - 400 * day, lastPromptedVersion: "1.6.0",
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testNotEligibleWithinCooldown() {
        XCTAssertFalse(ReviewPromptPolicy.isEligible(
            goodRideCount: 10, lastPromptedAtMillis: now - 30 * day, lastPromptedVersion: "1.5.0",
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testEligibleAfterCooldownOnNewVersion() {
        XCTAssertTrue(ReviewPromptPolicy.isEligible(
            goodRideCount: 10, lastPromptedAtMillis: now - 91 * day, lastPromptedVersion: "1.5.0",
            currentVersion: "1.6.0", nowMillis: now))
    }

    func testCooldownBoundaryExactly90DaysIsEligible() {
        XCTAssertTrue(ReviewPromptPolicy.isEligible(
            goodRideCount: 5, lastPromptedAtMillis: now - 90 * day, lastPromptedVersion: "1.5.0",
            currentVersion: "1.6.0", nowMillis: now))
    }
}
