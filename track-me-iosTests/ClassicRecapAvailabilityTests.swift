import Foundation
import SwiftData
import XCTest
@testable import track_me_ios

/// TASK-470 (iOS): Production-path SwiftData + FeatureFlagsManager regression for Classic Home's
/// `Recap ready` card (SCOPE_1.9.8 §6 & §13).
@MainActor
final class ClassicRecapAvailabilityTests: XCTestCase {
    func testProductionSwiftDataAndFeatureFlagGateReadyDisabledAndIneligibleRecapCard() throws {
        let suiteName = "test.recap.flags.\(UUID().uuidString)"
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        prefs.removePersistentDomain(forName: suiteName)
        defer { prefs.removePersistentDomain(forName: suiteName) }

        let flags = FeatureFlagsManager(defaults: prefs)
        let container = try ModelContainer(
            for: Ride.self, GPSPoint.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let mondayNov16 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12)))
        let prevWeekMon = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 8)))
        let prevWeekWed = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 9)))

        let r1 = Ride(startTime: prevWeekMon, title: "Monday ride")
        r1.endTime = prevWeekMon.addingTimeInterval(1_200)
        r1.distanceMeters = 3_200
        let r2 = Ride(startTime: prevWeekWed, title: "Wednesday walk")
        r2.endTime = prevWeekWed.addingTimeInterval(1_200)
        r2.distanceMeters = 3_000
        context.insert(r1)
        context.insert(r2)
        try context.save()

        let fetchedEligible = try context.fetch(FetchDescriptor<Ride>()).map(ClassicRecapRideInput.init(ride:))

        // 1. Disabled (`rx_recap = false`) -> never ready even with qualifying rides.
        XCTAssertFalse(flags.isEnabled(.rxRecap))
        XCTAssertNil(ClassicRecapAvailability.readyPeriod(
            rxRecapEnabled: flags.isEnabled(.rxRecap),
            rides: fetchedEligible,
            now: mondayNov16,
            timeZone: utc.timeZone
        ))

        // 2. Enabled (`rx_recap = true`) + qualifying rides -> ready (.week).
        flags.applyRemoteDocument([FeatureFlag.rxRecap.key: true])
        XCTAssertTrue(flags.isEnabled(.rxRecap))
        XCTAssertEqual(
            ClassicRecapAvailability.readyPeriod(
                rxRecapEnabled: flags.isEnabled(.rxRecap),
                rides: fetchedEligible,
                now: mondayNov16,
                timeZone: utc.timeZone
            ),
            .week
        )

        // 3. Ineligible (< 5.0 km, sample rides, or unfinished current week) -> nil even when enabled.
        context.delete(r1)
        context.delete(r2)

        let shortPrev = Ride(startTime: prevWeekMon, title: "Short")
        shortPrev.endTime = prevWeekMon.addingTimeInterval(600)
        shortPrev.distanceMeters = 1_500

        let samplePrev = Ride(startTime: prevWeekWed, title: "Sample")
        samplePrev.endTime = prevWeekWed.addingTimeInterval(600)
        samplePrev.distanceMeters = 4_500
        samplePrev.isSample = true

        let unfinishedCurrentWeekTue = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9)))
        let currentWeekRide = Ride(startTime: unfinishedCurrentWeekTue, title: "Current")
        currentWeekRide.endTime = unfinishedCurrentWeekTue.addingTimeInterval(900)
        currentWeekRide.distanceMeters = 8_000

        context.insert(shortPrev)
        context.insert(samplePrev)
        context.insert(currentWeekRide)
        try context.save()

        let fetchedIneligible = try context.fetch(FetchDescriptor<Ride>()).map(ClassicRecapRideInput.init(ride:))
        XCTAssertNil(ClassicRecapAvailability.readyPeriod(
            rxRecapEnabled: flags.isEnabled(.rxRecap),
            rides: fetchedIneligible,
            now: mondayNov16,
            timeZone: utc.timeZone
        ))
    }

    func testSkipsFetchAndEvaluationWhenEitherFlagIsOffAndProjectsOnlyFiveRideFields() throws {
        var fetchCalls = 0
        let sampleRide = [
            ClassicRecapRideInput(
                startTime: Date(timeIntervalSince1970: 1_794_240_000),
                endTime: Date(timeIntervalSince1970: 1_794_241_200),
                distanceMeters: 6_000
            ),
        ]

        XCTAssertFalse(ClassicRecapAvailability.isReady(
            classicLayoutOn: false,
            rxRecapEnabled: false
        ) {
            fetchCalls += 1
            return sampleRide
        })
        XCTAssertFalse(ClassicRecapAvailability.isReady(
            classicLayoutOn: true,
            rxRecapEnabled: false
        ) {
            fetchCalls += 1
            return sampleRide
        })
        XCTAssertFalse(ClassicRecapAvailability.isReady(
            classicLayoutOn: false,
            rxRecapEnabled: true
        ) {
            fetchCalls += 1
            return sampleRide
        })
        XCTAssertEqual(fetchCalls, 0, "Neither fetch nor readyPeriod should run when either flag is off")

        let descriptor = ClassicRecapAvailability.rideFetchDescriptor()
        XCTAssertEqual(descriptor.propertiesToFetch.count, 5)
        XCTAssertFalse(descriptor.propertiesToFetch.contains(\Ride.routePolyline))

        let container = try ModelContainer(
            for: Ride.self, GPSPoint.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let mondayNov16 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 12)))
        let prevMon = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 8)))
        let prevWed = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 9)))

        let r1 = Ride(startTime: prevMon, title: "Monday")
        r1.endTime = prevMon.addingTimeInterval(1_200)
        r1.distanceMeters = 3_200
        r1.routePolyline = "ignored_heavy_polyline"
        let r2 = Ride(startTime: prevWed, title: "Wednesday")
        r2.endTime = prevWed.addingTimeInterval(1_200)
        r2.distanceMeters = 3_000
        context.insert(r1)
        context.insert(r2)
        try context.save()

        XCTAssertFalse(ClassicRecapAvailability.isReady(
            classicLayoutOn: false,
            rxRecapEnabled: true,
            context: context,
            now: mondayNov16,
            timeZone: utc.timeZone
        ))
        XCTAssertTrue(ClassicRecapAvailability.isReady(
            classicLayoutOn: true,
            rxRecapEnabled: true,
            context: context,
            now: mondayNov16,
            timeZone: utc.timeZone
        ))

        r1.pendingDelete = true
        r1.purgePending = true
        try context.save()

        XCTAssertFalse(ClassicRecapAvailability.isReady(
            classicLayoutOn: true,
            rxRecapEnabled: true,
            context: context,
            now: mondayNov16,
            timeZone: utc.timeZone
        ))
    }

    func testPrioritizesYearOverMonthOverWeekAndRespectsMondayNineAmThreshold() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt

        let oct10 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 9)))
        let nov3 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 9)))
        let nov9 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9)))
        let nov11 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 9)))
        let nov16Before9 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 8, minute: 30)))
        let nov16At9 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 9)))
        let dec14 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 9)))
        let dec16 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9)))
        let dec21At9 = try XCTUnwrap(utc.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9)))

        let yearMonthWeek = [
            ClassicRecapRideInput(startTime: nov3, endTime: nov3.addingTimeInterval(900), distanceMeters: 4_000),
            ClassicRecapRideInput(startTime: nov3.addingTimeInterval(3_600), endTime: nov3.addingTimeInterval(4_500), distanceMeters: 2_500),
            ClassicRecapRideInput(startTime: dec14, endTime: dec14.addingTimeInterval(900), distanceMeters: 3_000),
            ClassicRecapRideInput(startTime: dec16, endTime: dec16.addingTimeInterval(900), distanceMeters: 3_000),
        ]
        XCTAssertEqual(
            ClassicRecapAvailability.readyPeriod(rxRecapEnabled: true, rides: yearMonthWeek, now: dec21At9, timeZone: utc.timeZone),
            .year
        )

        let monthAndWeek = [
            ClassicRecapRideInput(startTime: oct10, endTime: oct10.addingTimeInterval(900), distanceMeters: 4_000),
            ClassicRecapRideInput(startTime: oct10.addingTimeInterval(3_600), endTime: oct10.addingTimeInterval(4_500), distanceMeters: 2_000),
            ClassicRecapRideInput(startTime: nov9, endTime: nov9.addingTimeInterval(900), distanceMeters: 3_000),
            ClassicRecapRideInput(startTime: nov11, endTime: nov11.addingTimeInterval(900), distanceMeters: 3_000),
        ]
        XCTAssertEqual(
            ClassicRecapAvailability.readyPeriod(rxRecapEnabled: true, rides: monthAndWeek, now: nov16At9, timeZone: utc.timeZone),
            .month
        )

        let lastWeekOnly = [
            ClassicRecapRideInput(startTime: nov9, endTime: nov9.addingTimeInterval(900), distanceMeters: 3_000),
            ClassicRecapRideInput(startTime: nov11, endTime: nov11.addingTimeInterval(900), distanceMeters: 3_000),
        ]
        XCTAssertNil(ClassicRecapAvailability.readyPeriod(rxRecapEnabled: true, rides: lastWeekOnly, now: nov16Before9, timeZone: utc.timeZone))
        XCTAssertEqual(
            ClassicRecapAvailability.readyPeriod(rxRecapEnabled: true, rides: lastWeekOnly, now: nov16At9, timeZone: utc.timeZone),
            .week
        )
    }

    @MainActor
    func testReadyYearAndWeekCardsRequestMatchingRecapPeriodAndRespectFlagGuard() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let nov3 = utc.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 9))!
        let dec21At9 = utc.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!
        let nov9 = utc.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9))!
        let nov11 = utc.date(from: DateComponents(year: 2026, month: 11, day: 11, hour: 9))!
        let nov16At9 = utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 9))!

        let yearRides = [
            ClassicRecapRideInput(startTime: nov3, endTime: nov3.addingTimeInterval(900), distanceMeters: 4_000),
            ClassicRecapRideInput(startTime: nov3.addingTimeInterval(3_600), endTime: nov3.addingTimeInterval(4_500), distanceMeters: 2_500),
        ]
        let yearPeriod = ClassicRecapAvailability.readyPeriod(
            classicLayoutOn: true, rxRecapEnabled: true, now: dec21At9, timeZone: utc.timeZone
        ) { yearRides }
        XCTAssertEqual(yearPeriod, .year)

        let request = RecapOpenRequest()
        request.open(yearPeriod!.toRecapPeriod, source: .history, flagOn: false)
        XCTAssertNil(request.pendingPeriod, "rx_recap off must not request recap")
        request.open(yearPeriod!.toRecapPeriod, source: .history, flagOn: true)
        XCTAssertEqual(request.pendingPeriod, .year)
        XCTAssertEqual(request.consume(), .year)
        XCTAssertNil(request.consume())

        let weekRides = [
            ClassicRecapRideInput(startTime: nov9, endTime: nov9.addingTimeInterval(900), distanceMeters: 3_000),
            ClassicRecapRideInput(startTime: nov11, endTime: nov11.addingTimeInterval(900), distanceMeters: 3_000),
        ]
        let weekPeriod = ClassicRecapAvailability.readyPeriod(
            classicLayoutOn: true, rxRecapEnabled: true, now: nov16At9, timeZone: utc.timeZone
        ) { weekRides }
        XCTAssertEqual(weekPeriod, .week)
        request.open(weekPeriod!.toRecapPeriod, source: .history, flagOn: true)
        XCTAssertEqual(request.pendingPeriod, .week)
        XCTAssertEqual(request.consume(), .week)
        XCTAssertNil(request.pendingPeriod)
    }

    /// Product 28 Dec (build 142, as Android #121): Home's one recap card shows only while that
    /// recap is new; opened or closed with its X, it stays away, and the next recap shows again.
    func testHomeShowsARecapUntilOpenedOrClosedAndThenTheNextOne() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let dec10 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))
        let jan10 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 10, hour: 12)))

        // In December, the month recap is November's: its key is the window start, as Android's.
        let november = ClassicRecapAvailability.homeCardKey(period: .month, now: dec10, timeZone: utc)
        XCTAssertEqual(november, "month:1793491200000")
        XCTAssertEqual(ClassicRecapAvailability.visibleOnHome(.month, closedKey: nil, now: dec10, timeZone: utc), .month)
        XCTAssertNil(ClassicRecapAvailability.visibleOnHome(.month, closedKey: november, now: dec10, timeZone: utc))

        // In January, December's month recap and the year recap are other recaps: they show.
        XCTAssertEqual(ClassicRecapAvailability.homeCardKey(period: .month, now: jan10, timeZone: utc), "month:1796083200000")
        XCTAssertEqual(ClassicRecapAvailability.visibleOnHome(.month, closedKey: november, now: jan10, timeZone: utc), .month)
        XCTAssertEqual(ClassicRecapAvailability.homeCardKey(period: .year, now: jan10, timeZone: utc), "year:1767225600000")
        XCTAssertEqual(ClassicRecapAvailability.visibleOnHome(.year, closedKey: november, now: jan10, timeZone: utc), .year)
        XCTAssertNil(ClassicRecapAvailability.visibleOnHome(nil, closedKey: nil, now: jan10, timeZone: utc))
    }

    func testNextRefreshBoundaryMatchesMondayMonthAndYearRollovers() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!

        let mon859 = utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 8, minute: 59))!
        let mon900 = utc.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 9, minute: 0))!
        XCTAssertEqual(ClassicRecapAvailability.nextRefreshBoundary(after: mon859, timeZone: utc.timeZone), mon900)

        let nov30 = utc.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 23, minute: 0))!
        let dec1 = utc.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 0, minute: 0))!
        XCTAssertEqual(ClassicRecapAvailability.nextRefreshBoundary(after: nov30, timeZone: utc.timeZone), dec1)

        let dec30 = utc.date(from: DateComponents(year: 2027, month: 12, day: 30, hour: 23, minute: 0))!
        let dec31 = utc.date(from: DateComponents(year: 2027, month: 12, day: 31, hour: 0, minute: 0))!
        XCTAssertEqual(ClassicRecapAvailability.nextRefreshBoundary(after: dec30, timeZone: utc.timeZone), dec31)
    }
}
