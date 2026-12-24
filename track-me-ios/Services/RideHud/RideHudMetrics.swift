import Foundation

/// The ride screen's figures (SCOPE_1.9.8 §15, TASK-469). Pure, so the panel's rules are tested
/// without a ride:
/// - **One more line** under duration and distance: pace for Walk and Run, speed for Cycle,
///   Bike and Car, each with its average. Never both.
/// - **GPS pill** with the fix's accuracy.
///
/// Labels ("Pace", "Speed", "Avg") are the view's, through TASK-460. Unlike Android's HUD, which
/// shows pace per kilometre in both unit modes, iOS keeps today's behaviour: pace in the rider's
/// unit (/km or /mi).
enum RideHudMetrics {
    nonisolated enum Kind: Equatable, Sendable { case pace, speed }

    /// The figure and its average, without their label. `current` and `average` are bare numbers
    /// ("10:00", "24.5") beside `unit`; the accessibility values read whole ("10:00 /km").
    nonisolated struct Line: Equatable, Sendable {
        let kind: Kind
        let current: String
        let average: String
        let unit: String
        let currentAccessibility: String
        let averageAccessibility: String
    }

    /// §15: pace for Walk and Run; speed for everything else (Auto rides as a cycle).
    static func usesPace(_ persona: RidePersona) -> Bool {
        persona == .walk || persona == .run
    }

    /// Distance over the ride's duration as the panel shows it. Zero until there's both.
    static func averageSpeedMps(distanceMeters: Double, durationSeconds: TimeInterval) -> Double {
        guard durationSeconds > 0, distanceMeters.isFinite, distanceMeters > 0 else { return 0 }
        return distanceMeters / durationSeconds
    }

    static func line(persona: RidePersona, currentSpeedMps: Double, distanceMeters: Double,
                     durationSeconds: TimeInterval, unit: UnitSystem) -> Line {
        let current = max(0, currentSpeedMps.isFinite ? currentSpeedMps : 0)
        let average = averageSpeedMps(distanceMeters: distanceMeters, durationSeconds: durationSeconds)
        if usesPace(persona) {
            return Line(kind: .pace,
                        current: UnitFormatter.paceValue(mps: current, unit: unit),
                        average: UnitFormatter.paceValue(mps: average, unit: unit),
                        unit: UnitFormatter.paceUnitLabel(unit),
                        currentAccessibility: UnitFormatter.pace(mps: current, unit: unit),
                        averageAccessibility: UnitFormatter.pace(mps: average, unit: unit))
        }
        return Line(kind: .speed,
                    current: speedValue(current, unit),
                    average: speedValue(average, unit),
                    unit: UnitFormatter.speedUnitLabel(unit),
                    currentAccessibility: UnitFormatter.speed(mps: current, unit: unit),
                    averageAccessibility: UnitFormatter.speed(mps: average, unit: unit))
    }

    /// "GPS ±6 m" (or feet in imperial), or just "GPS" while the accuracy isn't known. As
    /// Android's `gpsAccuracyLabel`: rounded like elevation.
    static func gpsAccuracyLabel(_ accuracyMeters: Double?, unit: UnitSystem) -> String {
        guard let accuracyMeters, accuracyMeters.isFinite, accuracyMeters >= 0 else { return "GPS" }
        return "GPS ±\(UnitFormatter.elevation(meters: accuracyMeters, unit: unit))"
    }

    private static func speedValue(_ mps: Double, _ unit: UnitSystem) -> String {
        String(format: "%.1f", locale: Locale.current, mps * (unit == .imperial ? 2.236936 : 3.6))
    }
}
