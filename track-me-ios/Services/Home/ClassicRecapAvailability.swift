import Foundation

nonisolated enum ClassicRecapPeriod: String, Equatable, Sendable {
    case week, month, year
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
