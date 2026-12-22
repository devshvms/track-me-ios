import Foundation

/// TASK-426 / SCOPE_1.9.6 G5: what one upload reply said about viewers, when the server could tell.
///
/// `receivedAt` is seconds on `LivePresence.now()`, a monotonic clock that keeps counting while the
/// phone sleeps. Observations are aged on it, never on the wall clock, and live in memory only, so a
/// relaunch drops them. `observedAtServerMs` is compared only with other server times, to drop a
/// reply that lands after a newer one.
nonisolated struct PresenceObservation: Equatable, Sendable {
    let viewers: Int
    let observedAtServerMs: Int64
    let receivedAt: TimeInterval
}

/// The newest observation and, while every observation since has been a fresh confirmed zero,
/// when that run of zeros began.
nonisolated struct PresenceTrack: Equatable, Sendable {
    var latest: PresenceObservation? = nil
    var zeroSince: TimeInterval? = nil

    /// The track after one more successful upload. `next` is nil when the reply could not confirm a
    /// count (failed lookup, older server): that forgets everything, so idle needs a new grace
    /// period. A gap longer than `LivePresence.staleAfter` between zeros also starts the run again.
    func after(_ next: PresenceObservation?) -> PresenceTrack {
        guard let next else { return PresenceTrack() }
        if let previous = latest, next.observedAtServerMs < previous.observedAtServerMs { return self }
        if next.viewers > 0 { return PresenceTrack(latest: next) }
        var unbroken = false
        if let previous = latest, previous.viewers == 0, zeroSince != nil {
            let gap = next.receivedAt - previous.receivedAt
            unbroken = gap >= 0 && gap <= LivePresence.staleAfter
        }
        return PresenceTrack(latest: next, zeroSince: unbroken ? zeroSince : next.receivedAt)
    }
}

nonisolated enum LivePresence {
    /// Confirmed zero needed before uploads slow down. The brief asks for "a short grace period" and
    /// names no length: this is an engineering default for the measurement gate (SCOPE §4), which
    /// keeps `rx_live_idle_cadence` off until Product agrees the measured freshness.
    static let idleGrace: TimeInterval = 120

    /// The one-minute idle interval (brief §2, SCOPE G5). A slower rider setting still wins.
    static let idleInterval: TimeInterval = 60

    /// An observation older than this no longer confirms anything: the idle interval plus 30 s for
    /// network and OS delay. Stale presence uploads at the shipped cadence.
    static let staleAfter: TimeInterval = 90

    /// Seconds on `CLOCK_MONOTONIC`, which keeps counting while the phone sleeps and ignores wall
    /// clock changes. `systemUptime` stops during sleep, so a stale reply would look fresh on a
    /// locked phone.
    static func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
    }

    /// Reads the presence extension. Nil (unknown) unless the reply has `presenceKnown: true`, an
    /// integral nonnegative `activeViewers` and a positive integral `presenceObservedAt`. A reply
    /// without the extension, from an older server, is unknown too.
    static func parse(data: Data, receivedAt: TimeInterval) -> PresenceObservation? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let known = json["presenceKnown"] as? NSNumber, isBoolean(known), known.boolValue,
              let viewers = wholeNumber(json["activeViewers"]), viewers >= 0, viewers <= Int64(Int32.max),
              let observedAt = wholeNumber(json["presenceObservedAt"]), observedAt > 0 else {
            return nil
        }
        return PresenceObservation(viewers: Int(viewers), observedAtServerMs: observedAt, receivedAt: receivedAt)
    }

    /// True when uploads may slow to `idleInterval`: the switch is on, the newest observation is a
    /// fresh confirmed zero, and zeros have held for `idleGrace`.
    static func isIdle(enabled: Bool, track: PresenceTrack, now: TimeInterval) -> Bool {
        guard enabled, let latest = track.latest, let zeroSince = track.zeroSince, latest.viewers == 0 else {
            return false
        }
        let age = now - latest.receivedAt
        guard age >= 0, age <= staleAfter else { return false }
        return now - zeroSince >= idleGrace
    }

    /// The upload interval: the shipped one, or the idle minute when that is slower.
    static func interval(shipped: TimeInterval, idle: Bool) -> TimeInterval {
        idle ? max(shipped, idleInterval) : shipped
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func wholeNumber(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, !isBoolean(number) else { return nil }
        let double = number.doubleValue
        guard double.isFinite, double == double.rounded(.towardZero), abs(double) < 9.0e15 else { return nil }
        return Int64(double)
    }
}
