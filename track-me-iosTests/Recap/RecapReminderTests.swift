import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): the recap reminder's schedule, its stored state and the recap's telemetry
/// (SCOPE_1.9.8 §13). The schedule cases are Android's `RecapReminderScheduleTest`, so both phones
/// announce the same recap on the same day.
final class RecapReminderTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func due(_ now: Date, enabled: Bool = true, notified: @escaping (RecapPeriod) -> String? = { _ in nil },
                     eligible: @escaping (RecapWindow) -> Bool = { _ in true }) -> RecapWindow? {
        RecapReminderSchedule.duePeriod(now: now, calendar: utc, remindersEnabled: enabled, lastNotifiedKey: notified, isEligible: eligible)
    }

    // MARK: Schedule

    func testWeekReminderIsMondayFrom0900AndGoesOutOnce() {
        XCTAssertNil(due(at(2026, 12, 21, 8, 55)), "Monday before 09:00")
        let monday = at(2026, 12, 21, 9, 5)
        XCTAssertEqual(due(monday)?.period, .week)
        XCTAssertEqual(due(monday)?.key, "2026-W51")
        XCTAssertNil(due(monday, notified: { $0 == .week ? "2026-W51" : nil }), "already announced")
        XCTAssertNil(due(monday, enabled: false), "the Settings switch is off")
        XCTAssertNil(due(at(2026, 12, 22, 9, 5)), "Tuesday")
    }

    func testJanuaryFirstAnnouncesTheYearThenTheMonth() {
        let jan1 = at(2027, 1, 1, 10)
        XCTAssertEqual(due(jan1)?.period, .year)
        XCTAssertEqual(due(jan1)?.key, "2026")
        let month = due(jan1, notified: { $0 == .year ? "2026" : nil })
        XCTAssertEqual(month?.period, .month)
        XCTAssertEqual(month?.key, "2026-12")
    }

    func testTheYearIsAnnouncedOnAnyJanuaryDayAndOn31December() {
        XCTAssertEqual(due(at(2027, 1, 19, 9))?.key, "2026", "a January day that is no Monday or 1st")
        XCTAssertEqual(due(at(2027, 12, 31, 9))?.key, "2027")
        XCTAssertNil(due(at(2027, 12, 30, 9)), "30 Dec 2027 is a Thursday: nothing is due")
        XCTAssertNil(due(at(2027, 6, 15, 9)), "out of season")
    }

    func testARecapBelowTheFloorIsSkippedAndTheNextPeriodGetsItsTurn() {
        // 1 Feb 2027 is a Monday and a 1st: the month is below the floor, so the week goes out.
        let feb1 = at(2027, 2, 1, 9)
        let week = due(feb1, eligible: { $0.period != .month })
        XCTAssertEqual(week?.period, .week)
        XCTAssertEqual(week?.key, "2027-W04")
        XCTAssertNil(due(feb1, eligible: { _ in false }))
    }

    func testMondayFollowsTheRidersTimeZone() {
        // Monday 21 Dec 09:01 in Asia/Kolkata (UTC+5:30) is 03:31 UTC: due there, not in UTC.
        var kolkata = Calendar(identifier: .gregorian)
        kolkata.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let mondayNineIST = kolkata.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9, minute: 1))!
        let window = RecapReminderSchedule.duePeriod(now: mondayNineIST, calendar: kolkata, remindersEnabled: true,
                                                     lastNotifiedKey: { _ in nil }, isEligible: { _ in true })
        XCTAssertEqual(window?.key, "2026-W51")
        XCTAssertNil(due(mondayNineIST), "still Monday 03:31 in UTC")
    }

    // MARK: Scheduled ahead

    private func next(_ now: Date, calendar: Calendar? = nil, enabled: Bool = true,
                      notified: @escaping (RecapPeriod) -> String? = { _ in nil },
                      eligible: @escaping (RecapWindow) -> Bool = { _ in true }) -> (window: RecapWindow, fireAt: Date)? {
        RecapReminderSchedule.nextFire(after: now, calendar: calendar ?? utc, remindersEnabled: enabled,
                                       lastNotifiedKey: notified, isEligible: eligible)
    }

    func testMidweekTheNextMondayAt0900IsScheduled() {
        let fire = next(at(2026, 12, 23, 18))
        XCTAssertEqual(fire?.fireAt, at(2026, 12, 28, 9))
        XCTAssertEqual(fire?.window.key, "2026-W52", "Monday 28 Dec announces the week of 21 Dec")
    }

    func testOnTheDayBefore0900ItWaitsAndAfter0900ItFiresNowUnlessAnnounced() {
        XCTAssertEqual(next(at(2026, 12, 21, 8))?.fireAt, at(2026, 12, 21, 9))
        let late = at(2026, 12, 21, 11)
        XCTAssertEqual(next(late)?.fireAt, late, "due and not yet announced: now")
        XCTAssertEqual(next(late)?.window.key, "2026-W51")
        let announced = next(late, notified: { $0 == .week ? "2026-W51" : nil })
        XCTAssertEqual(announced?.fireAt, at(2026, 12, 28, 9), "announced: the next Monday")
    }

    func testAPeriodBelowTheFloorIsPassedOverForTheNextOne() {
        // The week of 21 Dec has too little: 31 Dec announces My 2026 instead.
        let fire = next(at(2026, 12, 23, 18), eligible: { $0.period != .week })
        XCTAssertEqual(fire?.fireAt, at(2026, 12, 31, 9))
        XCTAssertEqual(fire?.window.period, .year)
        XCTAssertEqual(fire?.window.key, "2026")
    }

    func testAfterTheNewYearIsAnnouncedTheFirstMondayIsNext() {
        let fire = next(at(2027, 1, 1, 10), notified: { $0 == .year ? "2026" : ($0 == .month ? "2026-12" : nil) })
        XCTAssertEqual(fire?.fireAt, at(2027, 1, 4, 9))
        XCTAssertEqual(fire?.window.period, .week)
    }

    func testNothingIsScheduledWithoutTripsOrWithRemindersOff() {
        XCTAssertNil(next(at(2026, 12, 23, 18), eligible: { _ in false }), "no period has trips")
        XCTAssertNil(next(at(2026, 12, 23, 18), enabled: false), "the Settings switch is off")
    }

    func testTheFireTimeIs0900WhereTheRiderIs() {
        var kolkata = Calendar(identifier: .gregorian)
        kolkata.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let fire = next(at(2026, 12, 23, 12), calendar: kolkata)
        XCTAssertEqual(fire?.fireAt, kolkata.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9)))
        XCTAssertEqual(fire?.fireAt, at(2026, 12, 28, 3, 30), "09:00 IST is 03:30 UTC")
    }

    // MARK: The weekly notice and the budget come first

    private func millis(_ date: Date) -> Int64 { Int64(date.timeIntervalSince1970 * 1000) }

    @MainActor
    func testAMondayWhoseFinishedWeekHadATripIsLeftToTheWeeklyNotice() {
        let monday = at(2026, 12, 28, 9)
        XCTAssertFalse(RecapReminderSchedule.allowsFire(at: monday, calendar: utc, lastProactiveSentAtMillis: nil,
                                                        tripsInWeek: { $0.key == "2026-W52" ? 1 : 0 }))
        XCTAssertTrue(RecapReminderSchedule.allowsFire(at: monday, calendar: utc, lastProactiveSentAtMillis: nil,
                                                       tripsInWeek: { _ in 0 }), "a quiet week: the weekly notice is silent")
        XCTAssertTrue(RecapReminderSchedule.allowsFire(at: at(2026, 12, 31, 9), calendar: utc, lastProactiveSentAtMillis: nil,
                                                       tripsInWeek: { _ in 5 }), "not a Monday")
    }

    @MainActor
    func testTheOneAWeekBudgetMustAllowTheDay() {
        let thursday = at(2026, 12, 31, 9)
        XCTAssertFalse(RecapReminderSchedule.allowsFire(at: thursday, calendar: utc,
                                                        lastProactiveSentAtMillis: millis(at(2026, 12, 28, 10)),
                                                        tripsInWeek: { _ in 0 }), "a notice went out 3 days before")
        XCTAssertTrue(RecapReminderSchedule.allowsFire(at: thursday, calendar: utc,
                                                       lastProactiveSentAtMillis: millis(at(2026, 12, 24, 9)),
                                                       tripsInWeek: { _ in 0 }), "exactly 7 days later")
    }

    @MainActor
    func testARefusedDayHandsTheReminderToTheNextDueDay() {
        // The weekly notice takes Monday 28 Dec (the week of 21 Dec had trips): 31 Dec announces My 2026.
        let fire = RecapReminderSchedule.nextFire(
            after: at(2026, 12, 23, 18), calendar: utc, remindersEnabled: true,
            lastNotifiedKey: { _ in nil }, isEligible: { _ in true },
            allowsFireAt: { RecapReminderSchedule.allowsFire(at: $0, calendar: self.utc, lastProactiveSentAtMillis: nil,
                                                             tripsInWeek: { _ in 3 }) })
        XCTAssertEqual(fire?.fireAt, at(2026, 12, 31, 9))
        XCTAssertEqual(fire?.window.key, "2026")
        let refusedNow = next(at(2026, 12, 21, 11), eligible: { _ in true })
        XCTAssertEqual(refusedNow?.fireAt, at(2026, 12, 21, 11), "control: due now when allowed")
        let deferred = RecapReminderSchedule.nextFire(
            after: at(2026, 12, 21, 11), calendar: utc, remindersEnabled: true,
            lastNotifiedKey: { _ in nil }, isEligible: { _ in true },
            allowsFireAt: { $0 > self.at(2026, 12, 21, 12) })
        XCTAssertEqual(deferred?.fireAt, at(2026, 12, 28, 9), "refused now: the next due day")
    }

    // MARK: The scheduled reminder

    @MainActor
    func testTheReminderSaysWhatAndroidSays() throws {
        let window = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 28, 9), calendar: utc))
        let trips = [at(2026, 12, 21, 7), at(2026, 12, 23, 7), at(2026, 12, 26, 7)].map {
            RecapTripCandidate(id: UUID(), startedAt: $0, distanceMeters: 4_000, persona: .walk)
        }
        let selection = RecapTripSelector.select(window: window, candidates: trips)
        let message = RecapReminderScheduler.message(for: selection, unit: .metric, localeCode: "en")
        XCTAssertEqual(message.title, "Your weekly recap is ready")
        XCTAssertTrue(message.body.hasPrefix("3 trips mapped · 12"), message.body)
        XCTAssertTrue(message.body.hasSuffix(". Tap to preview and share."), message.body)
    }

    @MainActor
    func testMonthAndYearTitlesNameTheMonthAndTheYearInTheAppsLanguage() throws {
        func title(_ period: RecapPeriod, _ now: Date, _ language: String) throws -> String {
            let window = try XCTUnwrap(RecapWindows.latestReady(period, now: now, calendar: utc))
            let trips = [window.start.addingTimeInterval(86_400), window.start.addingTimeInterval(2 * 86_400)].map {
                RecapTripCandidate(id: UUID(), startedAt: $0, distanceMeters: 4_000, persona: .walk)
            }
            return RecapReminderScheduler.message(for: RecapTripSelector.select(window: window, candidates: trips),
                                                  unit: .metric, localeCode: language, calendar: utc).title
        }
        XCTAssertEqual(try title(.month, at(2027, 1, 1, 9), "en"), "Your December recap is ready")
        XCTAssertEqual(try title(.month, at(2027, 1, 1, 9), "es"), "Tu resumen de diciembre está listo", "stand-alone, lower case")
        XCTAssertEqual(try title(.month, at(2027, 1, 1, 9), "de"), "Dein Dezember-Rückblick ist fertig")
        XCTAssertEqual(try title(.year, at(2026, 12, 31, 9), "en"), "Your 2026 recap is ready")
        XCTAssertEqual(try title(.year, at(2026, 12, 31, 9), "fr"), "Votre récap 2026 est prêt", "digits, never \"2 026\"")
        XCTAssertEqual(try title(.year, at(2026, 12, 31, 9), "ja"), "2026年のリキャップ動画ができました")
    }

    @MainActor
    func testADeliveredReminderSpendsTheBudgetWhenShownAndIsReportedOnce() {
        let defaults = freshDefaults()
        let preferences = RecapPreferences(defaults: defaults)
        let ledger = ProactiveLedger(defaults: defaults)
        let shown = at(2026, 12, 28, 9)
        let delivered = [(date: shown, period: Optional("week"), key: Optional("2026-W52"))]

        XCTAssertEqual(RecapReminderScheduler.settleDelivered(delivered, preferences: preferences, ledger: ledger), [.week])
        XCTAssertEqual(preferences.lastNotifiedKey(.week), "2026-W52", "announced: not scheduled again")
        XCTAssertEqual(ledger.lastProactiveSentAtMillis, millis(shown), "the budget is spent when it was shown")
        XCTAssertEqual(RecapReminderScheduler.settleDelivered(delivered, preferences: preferences, ledger: ledger), [],
                       "settled and reported once")
        let foreign: [(date: Date, period: String?, key: String?)] = [(shown, nil, nil), (shown, "fortnight", "x")]
        XCTAssertEqual(RecapReminderScheduler.settleDelivered(foreign, preferences: preferences, ledger: ledger), [])
    }

    // MARK: Tapping the reminder

    @MainActor
    func testATappedReminderAsksHistoryForItsPeriodOnce() {
        let request = RecapOpenRequest()
        let reminder: [AnyHashable: Any] = [RecapReminderScheduler.periodKey: "year", RecapReminderScheduler.windowKey: "2026"]
        request.openFromNotification(reminder, flagOn: true)
        XCTAssertEqual(request.pendingPeriod, .year)
        XCTAssertEqual(request.consume(), .year)
        XCTAssertNil(request.consume(), "consumed once")
        request.openFromNotification(["type": "live_share_started"], flagOn: true)
        XCTAssertNil(request.pendingPeriod, "not a recap reminder")
        request.openFromNotification(reminder, flagOn: false)
        XCTAssertNil(request.pendingPeriod, "rx_recap off: a reminder delivered earlier does nothing")
    }

    func testTheSheetOpensOnTheAnnouncedPeriodWhileItIsOffered() {
        XCTAssertEqual(RecapOpenRequest.openingPeriod(requested: .year, now: at(2026, 12, 31, 10), calendar: utc), .year)
        XCTAssertEqual(RecapOpenRequest.openingPeriod(requested: .year, now: at(2027, 1, 20, 10), calendar: utc), .year)
        XCTAssertEqual(RecapOpenRequest.openingPeriod(requested: .week, now: at(2027, 1, 20, 10), calendar: utc), .week)
        XCTAssertEqual(RecapOpenRequest.openingPeriod(requested: .year, now: at(2027, 2, 3, 10), calendar: utc),
                       RecapHistoryEntry.openingPeriod, "a year recap tapped in February: the usual period, not an empty sheet")
    }

    // MARK: Stored state

    private func freshDefaults() -> UserDefaults {
        let name = "RecapReminderTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testTheClosedHomeRecapCardIsKeptAndChangesNothingElse() {
        let defaults = freshDefaults()
        let prefs = RecapPreferences(defaults: defaults)
        XCTAssertNil(prefs.homeCardClosed)
        prefs.closeHomeCard("month:1793491200000")
        XCTAssertEqual(RecapPreferences(defaults: defaults).homeCardClosed, "month:1793491200000", "kept across launches")
        XCTAssertEqual(defaults.string(forKey: "recap_home_card_closed"), "month:1793491200000")
        XCTAssertTrue(prefs.remindersEnabled, "the reminder switch is untouched")
        XCTAssertNil(prefs.lastReadyKey(.month))
    }

    func testRemindersAreOnUntilTurnedOff() {
        let prefs = RecapPreferences(defaults: freshDefaults())
        XCTAssertTrue(prefs.remindersEnabled)
        prefs.remindersEnabled = false
        XCTAssertFalse(prefs.remindersEnabled)
        prefs.remindersEnabled = true
        XCTAssertTrue(prefs.remindersEnabled)
    }

    func testAnnouncedAndReadyRecapsAreKeptPerPeriod() throws {
        let defaults = freshDefaults()
        let prefs = RecapPreferences(defaults: defaults)
        let week = try XCTUnwrap(RecapWindows.latestReady(.week, now: at(2026, 12, 21, 10), calendar: utc))
        let month = try XCTUnwrap(RecapWindows.latestReady(.month, now: at(2026, 12, 21, 10), calendar: utc))
        XCTAssertNil(prefs.lastNotifiedKey(.week))
        prefs.recordNotified(week)
        XCTAssertEqual(RecapPreferences(defaults: defaults).lastNotifiedKey(.week), week.key)
        XCTAssertNil(prefs.lastNotifiedKey(.month))

        XCTAssertTrue(prefs.recordReady(month), "first time: send recap_ready")
        XCTAssertFalse(prefs.recordReady(month), "same recap: don't send it again")
        XCTAssertTrue(prefs.recordReady(week))
        XCTAssertEqual(prefs.lastReadyKey(.month), "2026-11")
    }

    // MARK: Telemetry

    func testRecapEventsCarryOnlyEnums() {
        XCTAssertEqual(RecapTelemetry.ready(.month), RecapTelemetryEvent(name: "recap_ready", properties: ["period": "month"]))
        XCTAssertEqual(RecapTelemetry.opened(.week, source: .worldHub).properties, ["period": "week", "source": "world_hub"])
        XCTAssertEqual(RecapTelemetry.exported(.year, durationSeconds: 48.7, result: .success),
                       RecapTelemetryEvent(name: "recap_exported", properties: ["period": "year", "duration_bucket": "45_50", "result": "success"]))
        XCTAssertEqual(RecapTelemetry.shared(.month, target: .saved).properties, ["period": "month", "target": "saved"])

        let allowed: Set<String> = ["period", "source", "duration_bucket", "result", "target"]
        for event in [RecapTelemetry.ready(.week), RecapTelemetry.opened(.week, source: .notification),
                      RecapTelemetry.exported(.week, durationSeconds: 12, result: .cancelled),
                      RecapTelemetry.shared(.week, target: .instagram)] {
            XCTAssertTrue(Set(event.properties.keys).isSubset(of: allowed), "\(event.name): no places, no km, no coordinates")
        }
    }

    func testDurationBucketsMatchAndroid() {
        XCTAssertEqual(RecapTelemetry.durationBucket(0), "lt15")
        XCTAssertEqual(RecapTelemetry.durationBucket(14.99), "lt15")
        XCTAssertEqual(RecapTelemetry.durationBucket(15), "15_30")
        XCTAssertEqual(RecapTelemetry.durationBucket(30), "30_45")
        XCTAssertEqual(RecapTelemetry.durationBucket(45), "45_50")
        XCTAssertEqual(RecapTelemetry.durationBucket(50), "45_50")
    }
}
