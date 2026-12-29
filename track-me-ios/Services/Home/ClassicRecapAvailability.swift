import Foundation
import SwiftData

nonisolated enum ClassicRecapPeriod: String, Equatable, Sendable {
    case week, month, year

    var toRecapPeriod: RecapPeriod {
        switch self {
        case .week: .week
        case .month: .month
        case .year: .year
        }
    }
}

nonisolated struct ClassicRecapRideInput: Equatable, Sendable {
    let startTime: Date
    let endTime: Date?
    let distanceMeters: Double
    let isSample: Bool
    let pendingDelete: Bool

    init(
        startTime: Date,
        endTime: Date?,
        distanceMeters: Double,
        isSample: Bool = false,
        pendingDelete: Bool = false
    ) {
        self.startTime = startTime
        self.endTime = endTime
        self.distanceMeters = distanceMeters
        self.isSample = isSample
        self.pendingDelete = pendingDelete
    }

    init(ride: Ride) {
        self.startTime = ride.startTime
        self.endTime = ride.endTime
        self.distanceMeters = ride.distanceMeters ?? 0
        self.isSample = ride.isSample
        self.pendingDelete = ride.pendingDelete || ride.purgePending
    }
}

/// TASK-470 / SCOPE_1.9.8 §6 & §13: Determines whether Classic Home's `Recap ready` card should
/// appear using the §13 rule (`>= 2` non-sample, non-pending-delete completed rides totaling
/// `>= 5.0` km in the latest ready Year, Month, or Week window) while `rx_recap` is enabled.
nonisolated enum ClassicRecapAvailability {
    static let minTrips = 2
    static let minTotalKm = 5.0
    static let launchYear = 2026
    static let weekReadyHourLocal = 9

    static let ridePropertiesToFetch: [PartialKeyPath<Ride>] = [
        \Ride.startTime,
        \Ride.endTime,
        \Ride.distanceMeters,
        \Ride.isSample,
        \Ride.pendingDelete,
    ]

    static func rideFetchDescriptor() -> FetchDescriptor<Ride> {
        var descriptor = FetchDescriptor<Ride>(
            predicate: #Predicate {
                !$0.isSample && !$0.pendingDelete && !$0.purgePending && $0.endTime != nil
            }
        )
        descriptor.propertiesToFetch = ridePropertiesToFetch
        return descriptor
    }

    @MainActor
    static func fetchRideInputs(in context: ModelContext) -> [ClassicRecapRideInput] {
        ((try? context.fetch(rideFetchDescriptor())) ?? []).map {
            ClassicRecapRideInput(
                startTime: $0.startTime,
                endTime: $0.endTime,
                distanceMeters: $0.distanceMeters ?? 0,
                isSample: $0.isSample,
                pendingDelete: $0.pendingDelete
            )
        }
    }

    static func readyPeriod(
        classicLayoutOn: Bool,
        rxRecapEnabled: Bool,
        now: Date = Date(),
        timeZone: TimeZone = .current,
        fetchRides: () -> [ClassicRecapRideInput]
    ) -> ClassicRecapPeriod? {
        guard classicLayoutOn && rxRecapEnabled else { return nil }
        return readyPeriod(
            rxRecapEnabled: true,
            rides: fetchRides(),
            now: now,
            timeZone: timeZone
        )
    }

    @MainActor
    static func readyPeriod(
        classicLayoutOn: Bool,
        rxRecapEnabled: Bool,
        context: ModelContext,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> ClassicRecapPeriod? {
        readyPeriod(
            classicLayoutOn: classicLayoutOn,
            rxRecapEnabled: rxRecapEnabled,
            now: now,
            timeZone: timeZone
        ) {
            fetchRideInputs(in: context)
        }
    }

    static func isReady(
        classicLayoutOn: Bool,
        rxRecapEnabled: Bool,
        now: Date = Date(),
        timeZone: TimeZone = .current,
        fetchRides: () -> [ClassicRecapRideInput]
    ) -> Bool {
        readyPeriod(
            classicLayoutOn: classicLayoutOn,
            rxRecapEnabled: rxRecapEnabled,
            now: now,
            timeZone: timeZone,
            fetchRides: fetchRides
        ) != nil
    }

    @MainActor
    static func isReady(
        classicLayoutOn: Bool,
        rxRecapEnabled: Bool,
        context: ModelContext,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> Bool {
        readyPeriod(
            classicLayoutOn: classicLayoutOn,
            rxRecapEnabled: rxRecapEnabled,
            context: context,
            now: now,
            timeZone: timeZone
        ) != nil
    }

    /// Names one recap: its period and the start of its window, in milliseconds, as Android's
    /// `ClassicRecapAvailability.homeCardKey` ("month:1764547200000").
    static func homeCardKey(period: ClassicRecapPeriod, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard let bounds = latestReadyBounds(period: period, now: now, timeZone: timeZone) else { return nil }
        return "\(period.rawValue):\(Int64((bounds.lowerBound.timeIntervalSince1970 * 1000).rounded()))"
    }

    /// The ready recap Home's one card shows: none once the rider opened it or closed it with its X
    /// (Product 28 Dec, as Android #121); the next recap shows again.
    static func visibleOnHome(_ period: ClassicRecapPeriod?, closedKey: String?, now: Date = Date(),
                              timeZone: TimeZone = .current) -> ClassicRecapPeriod? {
        guard let period else { return nil }
        guard let closedKey else { return period }
        return homeCardKey(period: period, now: now, timeZone: timeZone) == closedKey ? nil : period
    }

    /// Earliest future local boundary where recap readiness can change without a ride write
    /// (Monday 09:00, 1st of month, or Dec 31 — matching Android #91).
    static func nextRefreshBoundary(
        after now: Date,
        timeZone: TimeZone = .current
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2 // Monday
        let todayStart = calendar.startOfDay(for: now)
        let weekday = calendar.component(.weekday, from: todayStart)
        let daysSinceMonday = (weekday - 2 + 7) % 7
        let thisMonday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: todayStart) ?? todayStart
        let thisMondayReady = calendar.date(bySettingHour: weekReadyHourLocal, minute: 0, second: 0, of: thisMonday) ?? now
        let nextWeekReady = thisMondayReady > now
            ? thisMondayReady
            : (calendar.date(byAdding: .weekOfYear, value: 1, to: thisMondayReady) ?? now.addingTimeInterval(86_400))

        let comps = calendar.dateComponents([.year, .month], from: now)
        let year = comps.year ?? launchYear
        let month = comps.month ?? 1
        let thisMonthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? todayStart
        let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: thisMonthStart) ?? now.addingTimeInterval(86_400)

        let dec31ThisYear = calendar.date(from: DateComponents(year: year, month: 12, day: 31)) ?? todayStart
        let nextYearBoundary = dec31ThisYear > now
            ? dec31ThisYear
            : (calendar.date(from: DateComponents(year: year + 1, month: 12, day: 31)) ?? now.addingTimeInterval(86_400))

        return min(nextWeekReady, nextMonthStart, nextYearBoundary)
    }

    static func readyPeriod(
        rxRecapEnabled: Bool,
        rides: [ClassicRecapRideInput],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> ClassicRecapPeriod? {
        guard rxRecapEnabled else { return nil }
        let eligible = rides.filter {
            !$0.isSample && !$0.pendingDelete && $0.endTime != nil && $0.distanceMeters > 0
        }
        guard eligible.count >= minTrips else { return nil }

        for period in [ClassicRecapPeriod.year, .month, .week] {
            guard let bounds = latestReadyBounds(period: period, now: now, timeZone: timeZone) else {
                continue
            }
            let matching = eligible.filter { $0.startTime >= bounds.lowerBound && $0.startTime < bounds.upperBound }
            let totalKm = matching.reduce(0.0) { $0 + ($1.distanceMeters / 1000.0) }
            if matching.count >= minTrips && totalKm >= minTotalKm {
                return period
            }
        }
        return nil
    }

    static func latestReadyBounds(
        period: ClassicRecapPeriod,
        now: Date,
        timeZone: TimeZone
    ) -> Range<Date>? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2 // Monday
        let comps = calendar.dateComponents([.year, .month, .day, .weekday], from: now)
        guard let year = comps.year, let month = comps.month else { return nil }

        switch period {
        case .week:
            let todayStart = calendar.startOfDay(for: now)
            let weekday = calendar.component(.weekday, from: todayStart)
            let daysSinceMonday = (weekday - 2 + 7) % 7
            guard let thisMonday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: todayStart),
                  let readyAt = calendar.date(bySettingHour: weekReadyHourLocal, minute: 0, second: 0, of: thisMonday)
            else { return nil }
            let weeksBack = now >= readyAt ? -1 : -2
            guard let start = calendar.date(byAdding: .weekOfYear, value: weeksBack, to: thisMonday),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start)
            else { return nil }
            return start..<end

        case .month:
            guard let thisMonthStart = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                  let start = calendar.date(byAdding: .month, value: -1, to: thisMonthStart)
            else { return nil }
            return start..<thisMonthStart

        case .year:
            let day = comps.day ?? 1
            let targetYear: Int?
            if month == 1 {
                targetYear = year - 1
            } else if month == 12 && (day == 31 || year == launchYear) {
                targetYear = year
            } else {
                targetYear = nil
            }
            guard let targetYear,
                  let start = calendar.date(from: DateComponents(year: targetYear, month: 1, day: 1)),
                  let end = calendar.date(from: DateComponents(year: targetYear + 1, month: 1, day: 1))
            else { return nil }
            return start..<end
        }
    }
}
