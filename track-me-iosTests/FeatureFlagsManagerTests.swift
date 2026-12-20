import XCTest
@testable import track_me_ios

@MainActor
final class FeatureFlagsManagerTests: XCTestCase {

    private var suiteName: String!
    private var suiteDefaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "in.shvms.trackme.feature_flags.tests.\(UUID().uuidString)"
        suiteDefaults = UserDefaults(suiteName: suiteName)
        suiteDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        suiteDefaults.removePersistentDomain(forName: suiteName)
        suiteDefaults = nil
        suiteName = nil
    }

    func testOfflineFirstLaunchDefaultsEveryFlagFalseWithoutTouchingStandardDefaults() {
        let standardBefore = UserDefaults.standard.dictionaryRepresentation()
        let manager = FeatureFlagsManager(defaults: suiteDefaults)
        for flag in FeatureFlag.allCases {
            XCTAssertFalse(manager.isEnabled(flag), "\(flag.key) must default fail-closed to false")
        }
        XCTAssertNil(manager.lastRemoteSyncEpochMillis())
        let standardAfter = UserDefaults.standard.dictionaryRepresentation()
        XCTAssertEqual(Set(standardBefore.keys), Set(standardAfter.keys))
    }

    func testParserRejectsNonBooleanAndUnknownValuesCleanly() {
        let parsed = FeatureFlagsManager.parsePayload([
            FeatureFlag.rxJoinRides.key: NSNumber(value: true),
            FeatureFlag.rxLiveIdleCadence.key: "true",
            FeatureFlag.rxPathMatching.key: NSNumber(value: 1),
            FeatureFlag.rxFastestSplits.key: ["enabled": true],
            FeatureFlag.rxWalkDeparture.key: [true],
            "unknown_flag": NSNumber(value: true)
        ])
        XCTAssertEqual(parsed[.rxJoinRides], true)
        XCTAssertEqual(parsed[.rxLiveIdleCadence], false)
        XCTAssertEqual(parsed[.rxPathMatching], false)
        XCTAssertEqual(parsed[.rxFastestSplits], false)
        XCTAssertEqual(parsed[.rxWalkDeparture], false)
        XCTAssertEqual(parsed.count, FeatureFlag.allCases.count)
    }

    func testCachedValuesSurviveOfflineRestartAndFlipOnRemoteDisableOrMissingDoc() {
        let first = FeatureFlagsManager(defaults: suiteDefaults, clockMillis: { 1_700_000_000_000 })
        first.applyRemoteDocument([
            FeatureFlag.rxJoinRides.key: NSNumber(value: true),
            FeatureFlag.rxRideInspection.key: NSNumber(value: true)
        ])
        XCTAssertTrue(first.isEnabled(.rxJoinRides))
        XCTAssertNotNil(first.lastRemoteSyncEpochMillis())

        let restarted = FeatureFlagsManager(defaults: suiteDefaults, clockMillis: { 1_700_000_005_000 })
        XCTAssertTrue(restarted.isEnabled(.rxJoinRides))
        XCTAssertTrue(restarted.isEnabled(.rxRideInspection))
        XCTAssertFalse(restarted.isEnabled(.rxShareStudio))

        restarted.applyRemoteDocument([FeatureFlag.rxJoinRides.key: NSNumber(value: false)])
        XCTAssertFalse(restarted.isEnabled(.rxJoinRides))
        XCTAssertFalse(restarted.isEnabled(.rxRideInspection))

        restarted.applyRemoteDocument([FeatureFlag.rxShareStudio.key: NSNumber(value: true)])
        XCTAssertTrue(restarted.isEnabled(.rxShareStudio))
        restarted.clearRemoteOverrides()
        XCTAssertFalse(restarted.isEnabled(.rxShareStudio))
    }

    func testFeatureFlagsRemainDecoupledFromTelemetrySuppression() {
        XCTAssertFalse(TelemetryEnvironment.allowsDelivery, "Unit test environment suppresses telemetry")
        let manager = FeatureFlagsManager(defaults: suiteDefaults)
        manager.applyRemoteDocument([FeatureFlag.rxAchievements.key: NSNumber(value: true)])
        XCTAssertTrue(manager.isEnabled(.rxAchievements))
    }
}
