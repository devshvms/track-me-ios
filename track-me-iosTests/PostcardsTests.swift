import XCTest
@testable import track_me_ios

/// TASK-458 / SCOPE_1.9.8 §16: Postcards are derived from progress; only "seen", the first unlock
/// date and the pictures live on the device. Mirrors Android's `PostcardStoreTest`.
final class PostcardsTests: XCTestCase {
    private var catalog: WorldCatalog!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var directory: URL!

    override func setUpWithError() throws {
        catalog = try WorldCatalog.bundled(in: Bundle(for: WorldHostController.self))
        suiteName = "PostcardsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: directory)
    }

    func testTwentyThreeCheckpointsOnePostcardEach() {
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: 0, seenIds: [])
        XCTAssertEqual(states.count, 23)
        XCTAssertEqual(states.map(\.number), Array(1...23))
        XCTAssertEqual(states.first?.id, "marina")
        XCTAssertEqual(states.last?.id, "summit")
    }

    func testDayZeroHasMarinaUnlockedAndSeenSoNoDot() {
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: 0, seenIds: [])
        XCTAssertTrue(states[0].unlocked)
        XCTAssertTrue(states[0].seen, "Marina is there from day 0, without a New postcard dot")
        XCTAssertTrue(Postcards.unseenUnlocked(states).isEmpty)
        XCTAssertTrue(states[1].isNext)
        XCTAssertFalse(states[1].unlocked)
        XCTAssertEqual(states[1].minutesToGo, Int(catalog.checkpoints[1].minutes.rounded(.up)))
    }

    func testUnlockFollowsProgressOnly() {
        let fifth = catalog.checkpoints[4].minutes
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: fifth, seenIds: [])
        XCTAssertEqual(Postcards.unlockedCount(states), 5)
        XCTAssertEqual(states.filter(\.isNext).map(\.index), [5])
        XCTAssertEqual(Postcards.unseenUnlocked(states).map(\.id),
                       catalog.checkpoints[1...4].map(\.id))
        // Just short of the sixth: still five, and the ring is nearly full.
        let sixth = catalog.checkpoints[5].minutes
        let almost = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: sixth - 0.5, seenIds: [])
        XCTAssertEqual(Postcards.unlockedCount(almost), 5)
        XCTAssertEqual(almost[5].minutesToGo, 1)
        XCTAssertGreaterThan(almost[5].progressToNext, 0.9)
        XCTAssertLessThan(almost[5].progressToNext, 1)
        XCTAssertEqual(almost[6].progressToNext, 0)
    }

    func testBadProgressCountsAsZero() {
        for bad in [-5, Double.nan, -Double.infinity] {
            let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: bad, seenIds: [])
            XCTAssertEqual(Postcards.unlockedCount(states), 1, "\(bad)")
        }
        let all = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: .infinity, seenIds: [])
        XCTAssertEqual(Postcards.unlockedCount(all), 1, "non-finite never unlocks everything")
    }

    func testEverythingPastTheSummitIsUnlockedWithNoNext() {
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: 100_000, seenIds: [])
        XCTAssertEqual(Postcards.unlockedCount(states), 23)
        XCTAssertFalse(states.contains(where: \.isNext))
    }

    func testSeenAndDatesComeFromTheStoreAndSurviveRederiving() {
        let store = PostcardStore(defaults: defaults, directory: directory)
        let first = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordUnlockIfAbsent("lighthouse", at: first)
        store.recordUnlockIfAbsent("lighthouse", at: first.addingTimeInterval(86_400))
        store.markSeen("lighthouse")
        store.markSeen("lighthouse")

        XCTAssertEqual(store.seenIds(), ["lighthouse"])
        XCTAssertEqual(store.unlockDates(), ["lighthouse": first], "the first date stays")

        let states = Postcards.derive(checkpoints: catalog.checkpoints,
                                      progressMinutes: catalog.checkpoints[2].minutes,
                                      seenIds: store.seenIds(), unlockDates: store.unlockDates())
        XCTAssertTrue(states[1].seen)
        XCTAssertEqual(states[1].unlockDate, first)
        XCTAssertEqual(Postcards.unseenUnlocked(states).map(\.id), ["park"])
        // A date for a locked postcard is never shown.
        store.recordUnlockIfAbsent("summit", at: first)
        let again = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: 0,
                                     seenIds: [], unlockDates: store.unlockDates())
        XCTAssertNil(again[22].unlockDate)
    }

    // MARK: Build 142 (Product 28 Dec; parity with Android #118)

    func testOnlyTheNewestAlreadyUnlockedPostcardStartsNewAndSeedingRunsOnce() {
        let store = PostcardStore(defaults: defaults, directory: directory)
        let fifth = catalog.checkpoints[4].minutes
        XCTAssertTrue(store.seedSeenIfNeeded(checkpoints: catalog.checkpoints, progressMinutes: fifth))
        let states = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: fifth,
                                      seenIds: store.seenIds())
        XCTAssertEqual(Postcards.unseenUnlocked(states).map(\.id), [catalog.checkpoints[4].id])

        // Once only: a postcard unlocked later is New, and so stays the one before it if unopened.
        let seventh = catalog.checkpoints[6].minutes
        XCTAssertFalse(store.seedSeenIfNeeded(checkpoints: catalog.checkpoints, progressMinutes: seventh))
        let later = Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: seventh,
                                     seenIds: store.seenIds())
        XCTAssertEqual(Postcards.unseenUnlocked(later).map(\.id), catalog.checkpoints[4...6].map(\.id))
    }

    func testSeedingAtDayZeroMarksNothing() {
        let store = PostcardStore(defaults: defaults, directory: directory)
        XCTAssertFalse(store.seedSeenIfNeeded(checkpoints: catalog.checkpoints, progressMinutes: 0))
        XCTAssertTrue(store.seenIds().isEmpty)
        XCTAssertTrue(defaults.bool(forKey: PostcardStore.seenSeededKey))
    }

    func testEveryCheckpointHasItsOwnBundledPictureAndNoOtherPlaceIsUsed() throws {
        let bundle = Bundle(for: WorldHostController.self)
        for checkpoint in catalog.checkpoints {
            let picture = try XCTUnwrap(PostcardStore.bundledPicture(checkpoint.id, bundle: bundle), checkpoint.id)
            XCTAssertGreaterThan(picture.size.width, 0, checkpoint.id)
        }
        for bad in ["", "../gate", "nowhere", "spring-day/../gate"] {
            XCTAssertNil(PostcardStore.bundledPicture(bad, bundle: bundle), bad)
        }
        // Not drawn by the live world yet: the bundled picture, not the city's frame.
        let store = PostcardStore(defaults: defaults, directory: directory)
        XCTAssertFalse(store.hasPicture("gate"))
        XCTAssertNotNil(store.pictureOrBundled("gate"))
    }

    func testPicturesSaveOnlyRealImagesAndStayInTheirOwnFolder() throws {
        let store = PostcardStore(defaults: defaults, directory: directory)
        XCTAssertFalse(store.savePicture(dataURL: "data:text/plain;base64,aGVsbG8=", for: "gate"))
        XCTAssertFalse(store.savePicture(dataURL: "data:image/png;base64,bm90LWEtcG5n", for: "gate"))
        XCTAssertFalse(store.hasPicture("gate"))

        let png = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 5)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 5))
        }.pngData())
        XCTAssertTrue(store.savePicture(dataURL: "data:image/png;base64," + png.base64EncodedString(), for: "gate"))
        XCTAssertTrue(store.hasPicture("gate"))
        XCTAssertNotNil(store.picture("gate"))
        XCTAssertEqual(store.fileURL("../x/gate").deletingLastPathComponent().standardizedFileURL,
                       directory.standardizedFileURL)
    }

    func testStringsInEveryLanguage() {
        let ids = catalog.checkpoints.map(\.id) + ["launch"]
        let keys = ids.map(Postcards.nameKey) + [
            "postcardsTitle", "postcardCount", "postcardNew", "postcardShare", "postcardLockedA11y",
            "postcardPassedWalk", "postcardPassedRun", "postcardPassedRide", "postcardPassedDrive",
            "postcardsAlbumSub", "postcardsSeeAll", "postcardsPrivacy", "postcardsNewTag",
        ]
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            for key in keys {
                let value = LocalizationHelper.localized(key, localeCode: code)
                XCTAssertNotEqual(value, key, "\(key) missing in \(code)")
            }
        }
        XCTAssertEqual(LocalizationHelper.localized("checkpoint_gate", localeCode: "en"), "Plains Gate")
        XCTAssertEqual(LocalizationHelper.localized("checkpoint_gate", localeCode: "de"), "Tor der Ebene")
        // Product 12:08: the board's four texts, word for word.
        XCTAssertEqual(LocalizationHelper.localized("postcardsAlbumSub", localeCode: "en"),
                       "One for each place you pass in TrackMe World.")
        XCTAssertEqual(LocalizationHelper.localized("postcardsSeeAll", localeCode: "en"), "See all postcards")
        XCTAssertEqual(LocalizationHelper.localized("postcardsPrivacy", localeCode: "en"),
                       "Imaginary places only. The picture never shows where you really went.")
        XCTAssertEqual(LocalizationHelper.localized("postcardsNewTag", localeCode: "en"), "New")
        XCTAssertEqual(LocalizationHelper.localized("postcardsNewTag", localeCode: "hi"), "नया")
    }

    func testCardDateIsShortDayAndMonth() {
        // Product 13:10: the board's "25 Dec", with no year.
        let utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
        XCTAssertEqual(Postcards.dateText(date, locale: Locale(identifier: "en_US"), timeZone: utc), "Dec 25")
        XCTAssertEqual(Postcards.dateText(date, locale: Locale(identifier: "en_GB"), timeZone: utc), "25 Dec")
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            let text = Postcards.dateText(date, locale: Locale(identifier: code), timeZone: utc)
            XCTAssertFalse(text.contains("2026"), "\(code): \(text)")
        }
    }

    func testPersonaWording() {
        XCTAssertEqual(Postcards.passedKey(for: .walk), "postcardPassedWalk")
        XCTAssertEqual(Postcards.passedKey(for: .run), "postcardPassedRun")
        XCTAssertEqual(Postcards.passedKey(for: .cycling), "postcardPassedRide")
        XCTAssertEqual(Postcards.passedKey(for: .bikeDrive), "postcardPassedRide")
        XCTAssertEqual(Postcards.passedKey(for: .auto), "postcardPassedRide")
        XCTAssertEqual(Postcards.passedKey(for: .carDrive), "postcardPassedDrive")
    }

    func testTelemetryCarriesOnlyTheIndex() {
        XCTAssertEqual(HomeViewTelemetry.postcardViewed(checkpointIndex: 4),
                       HomeViewTelemetryEvent(name: "postcard_viewed", properties: ["checkpoint_index": "4"]))
        XCTAssertEqual(HomeViewTelemetry.postcardShared(checkpointIndex: 4),
                       HomeViewTelemetryEvent(name: "postcard_shared", properties: ["checkpoint_index": "4"]))
    }

    func testShareLinkCarriesTheCampaign() {
        XCTAssertEqual(Postcards.shareLink, "https://trackme.shvms.in/get?utm_campaign=postcard")
    }
}

extension PostcardsTests {
    func testProgressDatesOnlyTripCrossingsNotTheFirstLookOrARestore() {
        let store = PostcardStore(defaults: defaults, directory: directory)
        let cps = catalog.checkpoints
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        // First look at 1.9.8: remembers where progress stands, dates nothing.
        XCTAssertEqual(store.noteProgress(minutes: cps[3].minutes + 1, checkpoints: cps, now: day), [])
        XCTAssertTrue(store.unlockDates().isEmpty)
        // A trip that passes the fifth checkpoint dates it.
        XCTAssertEqual(store.noteProgress(minutes: cps[4].minutes + 2, checkpoints: cps, now: day), [cps[4].id])
        XCTAssertEqual(store.unlockDates()[cps[4].id], day)
        // Going down (a deleted trip) and up again never moves the first date.
        store.noteProgress(minutes: cps[4].minutes - 5, checkpoints: cps, now: day)
        store.noteProgress(minutes: cps[4].minutes + 3, checkpoints: cps, now: day.addingTimeInterval(86_400))
        XCTAssertEqual(store.unlockDates()[cps[4].id], day)
        // A restore-sized jump moves the marker without dating anything.
        XCTAssertEqual(store.noteProgress(minutes: cps[4].minutes + 5_000, checkpoints: cps, now: day), [])
        XCTAssertEqual(store.unlockDates().count, 1)
        XCTAssertEqual(store.noteProgress(minutes: .nan, checkpoints: cps, now: day), [])
    }

    func testWorldMinutesFloorAsTheWorldDoes() {
        XCTAssertEqual(PostcardStore.worldMinutes(gamificationMillis: 179_999), 2)
        XCTAssertEqual(PostcardStore.worldMinutes(gamificationMillis: -5), 0)
    }
}
