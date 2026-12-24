#if DEBUG
import Foundation
import SwiftData

/// TASK-441 / SCOPE_1.9.6 §4: the synthetic 1 h and 8 h rides Ride Details is measured on
/// (p95 frame < 17 ms on both). Debug builds only. The twin of Android's `QaFixtureRides`, with the
/// same generator, so both platforms are measured on the same shape.
///
/// Generated, never recorded: a 1 Hz cycling trace on an invented loop with speed and altitude
/// variation and an auto-pause every 20 minutes. The same length and start time always give the
/// same ride. Stored as a `RideSource.qaFixture` sample: never synced, out of stats, awards and
/// progress, deletable from History in one tap.
nonisolated enum QaFixtureRides {
    enum Length: CaseIterable {
        case oneHour, eightHours

        var hours: Int { self == .oneHour ? 1 : 8 }
        var title: String { self == .oneHour ? "QA fixture · 1 h" : "QA fixture · 8 h" }
    }

    struct Sample: Equatable {
        var latitude: Double
        var longitude: Double
        var altitude: Double
        var accuracy: Double
        var speed: Double
        var offset: TimeInterval
        var isPaused: Bool
    }

    struct Trace: Equatable {
        var samples: [Sample]
        var distanceMeters: Double
        var maxSpeedMps: Double
        var pausedSeconds: Int
        var durationSeconds: Int
        var movingSeconds: Int { max(1, durationSeconds - pausedSeconds) }
    }

    static let sourceInfo = "TrackMe QA fixture"

    // An invented origin; no rider has been here on our record.
    private static let originLat = 12.9000
    private static let originLon = 77.6500
    private static let metersPerDegLat = 111_320.0
    private static let pauseEverySeconds = 20 * 60
    private static let pauseSeconds = 120

    static func trace(_ length: Length) -> Trace {
        let seconds = length.hours * 3_600
        let metersPerDegLon = metersPerDegLat * cos(originLat * .pi / 180)
        var seed = UInt64(0x2545F491 + length.hours)
        func noise() -> Double { // Deterministic in [-1, 1).
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(UInt64(1) << 53) * 2 - 1
        }

        var north = 0.0, east = 0.0, distance = 0.0, maxSpeed = 0.0
        var paused = 0
        var samples: [Sample] = []
        samples.reserveCapacity(seconds + 1)
        for t in 0...seconds {
            // From minute 20, never at the very end: the ride starts and finishes moving.
            let isPaused = t >= pauseEverySeconds && t < seconds && t % pauseEverySeconds < pauseSeconds
            let time = Double(t)
            let speed = isPaused ? 0 : max(1.5, 6.5 + 2 * sin(time / 300) + 0.6 * noise())
            if t > 0 {
                if isPaused {
                    paused += 1
                } else {
                    // A slow turn closes a loop roughly every 40 minutes.
                    let heading = 2 * .pi * time / 2_400 + 0.3 * sin(time / 97)
                    north += speed * cos(heading)
                    east += speed * sin(heading)
                    distance += speed
                }
            }
            maxSpeed = max(maxSpeed, speed)
            samples.append(Sample(
                latitude: originLat + north / metersPerDegLat,
                longitude: originLon + east / metersPerDegLon,
                altitude: 900 + 40 * sin(time / 900) + 6 * sin(time / 61),
                accuracy: 5 + 2 * noise(),
                speed: speed,
                offset: time,
                isPaused: isPaused
            ))
        }
        return Trace(samples: samples, distanceMeters: distance, maxSpeedMps: maxSpeed,
                     pausedSeconds: paused, durationSeconds: seconds)
    }

    /// Inserts and saves a finished ride, its points and its dashboard metadata.
    ///
    /// The ride is saved first and its points go in saved chunks. Handing SwiftData one unsaved ride
    /// holding 28,801 unsaved points (`ride.points = …` then `insert(ride)`) kept the main thread in
    /// `insert` for about 90 s on the Simulator; so did linking every point to an unsaved ride.
    @MainActor
    @discardableResult
    static func insertRide(_ length: Length, startTime: Date, into context: ModelContext, chunk: Int = 1_000) async throws -> Ride {
        let trace = trace(length)
        let ride = Ride(startTime: startTime, sourceInfo: sourceInfo, title: length.title)
        ride.endTime = startTime.addingTimeInterval(TimeInterval(trace.durationSeconds))
        ride.persona = RidePersona.cycling.rawValue
        ride.source = RideSource.qaFixture
        ride.isSample = true
        ride.distanceMeters = trace.distanceMeters
        ride.movingDurationMillis = Int64(trace.movingSeconds) * 1_000
        ride.maxSpeedMps = trace.maxSpeedMps
        ride.avgSpeedMps = trace.distanceMeters / Double(trace.movingSeconds)
        ride.pointCount = trace.samples.count
        context.insert(ride)
        try context.save()

        var points: [GPSPoint] = []
        points.reserveCapacity(trace.samples.count)
        for start in stride(from: 0, to: trace.samples.count, by: chunk) {
            for sample in trace.samples[start..<min(start + chunk, trace.samples.count)] {
                let point = GPSPoint(
                    latitude: sample.latitude,
                    longitude: sample.longitude,
                    altitude: sample.altitude,
                    accuracy: sample.accuracy,
                    speed: sample.speed,
                    timestamp: startTime.addingTimeInterval(sample.offset),
                    isPaused: sample.isPaused,
                    pauseOrigin: sample.isPaused ? PauseOriginWire.auto : nil
                )
                context.insert(point)
                point.ride = ride
                points.append(point)
            }
            try context.save()
            await Task.yield() // Lets the UI draw between chunks; the 8 h ride takes ~20 s.
        }
        ride.elevationGainMeters = RideMetrics.elevationGainMeters(from: points)
        // The relationship isn't materialised before a save; hand over the points just built.
        ride.refreshDashboardMetadata(freshPoints: points)
        return ride
    }
}

/// TASK-441: loads or removes the QA fixture rides. Debug builds only, driven by launch arguments:
///
///     xcrun simctl launch <device> in.shvms.track-me-ios -qaImportFixtures all|1h|8h
///     xcrun simctl launch <device> in.shvms.track-me-ios -qaDeleteFixtures YES
///
/// (On a phone: the same arguments in the Xcode scheme.) Never import into a real account's phone.
@MainActor
enum QaFixtureImporter {
    static func runLaunchArguments(context: ModelContext, defaults: UserDefaults = .standard) {
        let deleting = defaults.bool(forKey: "qaDeleteFixtures")
        let which = defaults.string(forKey: "qaImportFixtures")
        guard deleting || which != nil else { return }
        // After launch, not during it: the import yields between chunks so the first frame and
        // the UI aren't held up.
        Task { @MainActor in
            if deleting { _ = try? delete(context: context) }
            if let which { _ = try? await importFixtures(lengths(for: which), context: context) }
        }
    }

    static func lengths(for argument: String) -> [QaFixtureRides.Length] {
        switch argument.lowercased() {
        case "1h": return [.oneHour]
        case "8h": return [.eightHours]
        default: return QaFixtureRides.Length.allCases
        }
    }

    @discardableResult
    static func importFixtures(_ lengths: [QaFixtureRides.Length], context: ModelContext, now: Date = Date()) async throws -> [Ride] {
        // Ends a minute ago, so it sorts as the newest ride without overlapping a real one in progress.
        let end = now.addingTimeInterval(-60)
        var rides: [Ride] = []
        for length in lengths {
            let start = end.addingTimeInterval(-TimeInterval(length.hours * 3_600))
            rides.append(try await QaFixtureRides.insertRide(length, startTime: start, into: context))
        }
        try context.save()
        HomeDashboardRepository.shared.invalidate()
        NSLog("TrackMe QA: imported %d fixture ride(s)", rides.count)
        return rides
    }

    @discardableResult
    static func delete(context: ModelContext) throws -> Int {
        let qa = RideSource.qaFixture
        let ids = try context.fetch(FetchDescriptor<Ride>(predicate: #Predicate { $0.source == qa })).map(\.id)
        // Batch deletes: `context.delete(ride)` cascades point by point and kept the main thread
        // busy for over 10 minutes on the 8 h ride's 28,801 points.
        for id in ids {
            try context.delete(model: GPSPoint.self, where: #Predicate { $0.ride?.id == id })
        }
        try context.delete(model: Ride.self, where: #Predicate { $0.source == qa })
        try context.save()
        HomeDashboardRepository.shared.invalidate()
        NSLog("TrackMe QA: deleted %d fixture ride(s)", ids.count)
        return ids.count
    }
}
#endif
