import SwiftUI
import WebKit
import XCTest
@testable import track_me_ios

/// TASK-456: the Gamified Home's start-up calls, the app's init for the World, and that the
/// screen falls back to the sky when there is no World page (SCOPE_1.9.8 §3, §6).
@MainActor
final class WorldHomeScreenTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        super.tearDown()
    }

    func testAppInitUsesTheAppLanguageStringsAndBundledCheckpoints() throws {
        let options = try XCTUnwrap(WorldInitOptions.forApp(reduceMotion: true, displayScale: 3, localeCode: "de"))
        XCTAssertEqual(options.lang, "de")
        XCTAssertEqual(options.quality, .auto)
        XCTAssertTrue(options.reduceMotion)
        XCTAssertEqual(options.dpr, 3)
        XCTAssertEqual(options.strings, WorldStrings.forWorld(localeCode: "de"))
        let catalog = try WorldCatalog.decode(options.data)
        XCTAssertEqual(catalog, try WorldCatalog.bundled())
        XCTAssertEqual(WorldInitOptions.forApp(reduceMotion: false, displayScale: 0)?.dpr, 1)
        XCTAssertNil(WorldInitOptions.forApp(reduceMotion: false, displayScale: 2, bundle: Bundle(for: XCTestCase.self)),
                     "no checkpoints in the bundle: nil, so the host shows the 2.5D image")
    }

    func testStartUpSendsProgressThenTheLocalSeasonAndHour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 17, minute: 30))!
        let commands = WorldHomeSync.commands(minutes: 125, now: now, locale: Locale(identifier: "en_IN"), calendar: calendar)
        XCTAssertEqual(commands, [
            .setProgress(minutes: 125, glowFromMinutes: nil),
            .setSeason(country: "IN", month: 11),
            .setTime(hour: 17.5),
        ])
        XCTAssertEqual(WorldHomeSync.commands(minutes: -4, now: now, calendar: calendar).first,
                       .setProgress(minutes: 0, glowFromMinutes: nil))
    }

    func testScreenWithoutAWorldPageShowsTheSkyAndNoWebView() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("world-home-\(UUID().uuidString)", isDirectory: true)
        directories.append(directory)
        let options = WorldInitOptions(dpr: 2, quality: .low, reduceMotion: true, lang: "en", strings: [:], data: Data("{}".utf8))
        let controller = WorldHostController(initOptions: options, pageURL: nil, frameCache: WorldFrameCache(directory: directory))
        let catalog = try WorldCatalog.bundled()
        let model = WorldHomeModel(
            content: WorldHudContent(progress: catalog.progress(atMinutes: 0), catalog: catalog, weekDone: 0, weekGoal: 3, localeCode: "en"),
            minutes: 0, lastTrip: nil, weekLines: [], topCard: nil
        )
        let screen = WorldHomeScreen(controller: controller, model: model, actions: WorldHudActions(),
                                     toggle: { Text(verbatim: "toggle") },
                                     activityChip: { Text(verbatim: "chip") },
                                     startControl: { Text(verbatim: "Start") })
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: screen)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        defer { window.isHidden = true; controller.tearDown() }

        func webViews(in view: UIView) -> [WKWebView] {
            (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webViews)
        }
        // No page in the bundle here: the host falls back, so the 2.5D image shows and no web
        // view is kept on screen.
        XCTAssertTrue(controller.state.isShowingFallback)
        XCTAssertTrue(webViews(in: window).isEmpty)
    }

    func testModelUsesTheMovingLevelMinutesAndThisWeeksTripsAgainstTheDefaultGoal() throws {
        let catalog = try WorldCatalog.bundled()
        let week = WorldWeekNumbers(trips: 2, distanceMeters: 24_640, activeMillis: (60 + 42) * 60_000)
        let model = WorldHomeModel.make(gamificationMillis: 125 * 60_000 + 59_000, week: week, lastTrip: nil,
                                        unit: .metric, catalog: catalog, localeCode: "en")
        XCTAssertEqual(model.minutes, 125, "whole minutes, rounded down")
        XCTAssertEqual(model.content, WorldHudContent(progress: catalog.progress(atMinutes: 125), catalog: catalog,
                                                      weekDone: 2, weekGoal: 3, localeCode: "en"))
        XCTAssertEqual(model.content.weekRingText, "2/3")
        XCTAssertNil(model.lastTrip, "waits for the TASK-460 string")
        XCTAssertEqual(model.weekLines, [UnitFormatter.distance(meters: 24_640, unit: .metric, decimals: 1),
                                          dashboardDuration((60 + 42) * 60_000)])
        let empty = WorldHomeModel.make(gamificationMillis: -5, week: WorldWeekNumbers(trips: 0, distanceMeters: 0, activeMillis: 0),
                                        lastTrip: nil, unit: .metric, catalog: catalog)
        XCTAssertEqual(empty.minutes, 0)
    }


    /// Product 28 Dec 08:06: 2027 Home gets the recap card, as Android's and `Gamified.jpg`: Classic's
    /// words, an X, and none unless Home passes one (only while the recap is new).
    func testTheRecapCardHasClassicsWordsAndAnXAndShowsOnlyWhenGiven() throws {
        let card = WorldTopCard.recap(localeCode: "en")
        XCTAssertEqual(card.title, LocalizationHelper.localized("Recap ready", localeCode: "en"))
        XCTAssertEqual(card.detail, "Preview and share your trips as a short video")
        XCTAssertEqual(card.actionTitle, LocalizationHelper.localized("classicRecapWatch", localeCode: "en"))
        XCTAssertEqual(card.closeLabel, "Close")
        XCTAssertEqual(card.accessibilityLabel, "\(card.title), \(card.detail)")
        for code in ["es", "fr", "de", "hi", "ja", "zh-Hans"] {
            let local = WorldTopCard.recap(localeCode: code)
            XCTAssertNotEqual(local.detail, card.detail, "detail in \(code)")
            XCTAssertNotEqual(local.closeLabel, "Close", "Close in \(code)")
        }

        let catalog = try WorldCatalog.bundled()
        let week = WorldWeekNumbers(trips: 0, distanceMeters: 0, activeMillis: 0)
        XCTAssertNil(WorldHomeModel.make(gamificationMillis: 0, week: week, lastTrip: nil, unit: .metric,
                                         catalog: catalog).topCard)
        XCTAssertEqual(WorldHomeModel.make(gamificationMillis: 0, week: week, lastTrip: nil, unit: .metric,
                                           catalog: catalog, topCard: card).topCard, card)
    }

    func testLastTripPostcardShowsOnlyOnceItsKickerStringExists() throws {
        let catalog = try WorldCatalog.bundled()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let sunday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 7))!
        let trip = WorldLastTrip(persona: .walk, distanceMeters: 3_240, startedAt: sunday)
        let week = WorldWeekNumbers(trips: 1, distanceMeters: 3_240, activeMillis: 40 * 60_000)

        let waiting = WorldHomeModel.make(gamificationMillis: 0, week: week, lastTrip: trip, unit: .metric, catalog: catalog,
                                          localeCode: "en", calendar: calendar)
        XCTAssertNil(waiting.lastTrip, "no TASK-460 kicker yet: no invented text")

        let card = WorldTripPostcard.make(trip, kickerFormat: "Last trip · %1$@", unit: .metric, localeCode: "en", calendar: calendar)
        let distance = UnitFormatter.distance(meters: 3_240, unit: .metric, decimals: 1)
        XCTAssertEqual(card.kicker, "Last trip · Sun")
        XCTAssertEqual(card.title, "Walk · \(distance)")
        XCTAssertEqual(card.accessibilityLabel, "Walk, \(distance), Sunday")
        let german = WorldTripPostcard.make(trip, kickerFormat: "Letzte Fahrt · %1$@", unit: .metric, localeCode: "de", calendar: calendar)
        XCTAssertTrue(german.kicker.hasPrefix("Letzte Fahrt · So"), "the weekday in the app language, \(german.kicker)")
    }

    func testTheStillWorldIsTheRidersLastCheckpointOncePastTheStart() throws {
        let checkpoints = try WorldCatalog.bundled().checkpoints
        XCTAssertNil(WorldStill.placeId(minutes: 0, checkpoints: checkpoints), "at the start: the city's frame")
        XCTAssertNil(WorldStill.placeId(minutes: -5, checkpoints: checkpoints))
        let third = Int(checkpoints[2].minutes.rounded(.up))
        XCTAssertEqual(WorldStill.placeId(minutes: third, checkpoints: checkpoints), checkpoints[2].id)
        XCTAssertEqual(WorldStill.placeId(minutes: 1_000_000, checkpoints: checkpoints), checkpoints.last?.id)
        for checkpoint in checkpoints.dropFirst() {
            XCTAssertNotNil(PostcardStore.bundledPictureURL(checkpoint.id, bundle: Bundle(for: WorldHostController.self)),
                            checkpoint.id)
        }
    }

    func testThe3DPausedLineAndShow3DShipInEveryLanguage() throws {
        let app = Bundle(for: WorldHostController.self)
        for code in ["en", "es", "fr", "de", "hi", "ja", "zh-Hans"] {
            let path = try XCTUnwrap(app.path(forResource: code, ofType: "lproj"), code)
            let bundle = try XCTUnwrap(Bundle(path: path), code)
            for key in ["worldPausedBattery", "worldPausedMotion", "worldShow3d"] {
                let value = bundle.localizedString(forKey: key, value: "MISSING", table: nil)
                XCTAssertFalse(value == "MISSING" || value == key || value.isEmpty, "\(code) \(key)")
            }
        }
        let en = try XCTUnwrap(app.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        XCTAssertEqual(en.localizedString(forKey: "worldPausedBattery", value: nil, table: nil),
                       "3D is paused while power saving is on")
        XCTAssertEqual(en.localizedString(forKey: "worldShow3d", value: nil, table: nil), "Show 3D")
    }

    func testTheLastTripKickerShipsInEveryLanguageWithTheWeekday() throws {
        let catalog = try WorldCatalog.bundled()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let sunday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 7))!
        let trip = WorldLastTrip(persona: .walk, distanceMeters: 3_240, startedAt: sunday)
        let week = WorldWeekNumbers(trips: 1, distanceMeters: 3_240, activeMillis: 40 * 60_000)
        let expected = ["en": "Last trip · ", "es": "Último viaje · ", "fr": "Dernier trajet · ", "de": "Letzte Aktivität · ",
                        "hi": "पिछली यात्रा · ", "ja": "前回のアクティビティ · ", "zh-Hans": "上次行程 · "]
        for (code, prefix) in expected {
            let format = try XCTUnwrap(WorldStrings.text("hud_last_trip_kicker", localeCode: code), code)
            XCTAssertEqual(format, prefix + "%1$@", code)
            let model = WorldHomeModel.make(gamificationMillis: 0, week: week, lastTrip: trip, unit: .metric, catalog: catalog,
                                            lastTripKickerFormat: format, localeCode: code, calendar: calendar)
            let kicker = try XCTUnwrap(model.lastTrip?.kicker, code)
            XCTAssertTrue(kicker.hasPrefix(prefix) && kicker.count > prefix.count, "\(code): \(kicker)")
            XCTAssertFalse(kicker.contains("%"), "\(code): \(kicker)")
        }
        XCTAssertNil(WorldStrings.forWorld(localeCode: "en")["hud_last_trip_kicker"], "HUD-only: the world never gets it")
    }

}
