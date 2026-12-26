import Foundation

/// The ride screen's figures and map status rules (SCOPE_1.9.8 §15, TASK-469). Pure, so the
/// panel's layout rules are tested without a live recording:
/// - **One more line** under duration and distance: pace for Walk and Run, speed for Cycle,
///   Bike and Car, each with its average. Never both.
/// - **GPS pill** with the fix's accuracy.
/// - **Map status pills** (GPS / warning, Auto-pause / Paused, Hands-free, Offline shield) and
///   the **Live chip** beneath them.
///
/// Labels ("Pace", "Speed", "Avg Pace", "Avg Speed") live in the view and Localizable.xcstrings.
/// Pace and speed both follow the rider's distance unit (`/km` or `/mi`, `km/h` or `mph`).
enum RideHudMetrics {
    nonisolated enum Kind: Equatable, Sendable { case pace, speed }
    nonisolated enum GpsSignal: Equatable, Sendable { case good, fair, poor }

    /// Signal quality bucket for the compact GPS pill dot: green <= 15 m, amber <= 30 m, red > 30 m or unknown.
    static func gpsSignal(_ accuracyMeters: Double?) -> GpsSignal {
        guard let accuracyMeters, accuracyMeters.isFinite, accuracyMeters >= 0 else { return .poor }
        if accuracyMeters <= 15 { return .good }
        if accuracyMeters <= 30 { return .fair }
        return .poor
    }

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

    /// Formatted start time for Row 1 (`"Started 8:15 AM"` / `"शुरू 8:15 am"`). Returns `nil`
    /// when the start timestamp isn't set.
    static func formatStartTimeLabel(
        _ startTime: Date?,
        localeCode: String? = nil,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let startTime else { return nil }
        let resolvedLocale = localeCode.map { Locale(identifier: $0) } ?? LocalizationHelper.selectedLocale
        let formatter = DateFormatter()
        formatter.locale = resolvedLocale
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let timeText = formatter.string(from: startTime)
        let format = LocalizationHelper.localized("Started %1$@", localeCode: localeCode)
        return String(format: format, locale: resolvedLocale, timeText)
    }

    private static func speedValue(_ mps: Double, _ unit: UnitSystem) -> String {
        String(format: "%.1f", locale: Locale.current, mps * (unit == .imperial ? 2.236936 : 3.6))
    }
}

/// Pure lock-and-stop guard for the active HUD buttons and slider.
nonisolated enum RideHudControlPolicy {
    static func isInteractive(isTouchLocked: Bool, isStopping: Bool = false) -> Bool {
        !isTouchLocked && !isStopping
    }
}

/// Pure stop-slider state separating a pending stop confirmation delay from a confirmed stop.
nonisolated struct RideStopControlState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case idle
        case pendingStop
    }

    private(set) var phase: Phase = .idle

    var isPendingStop: Bool { phase == .pendingStop }

    func isInteractive(isTouchLocked: Bool) -> Bool {
        RideHudControlPolicy.isInteractive(isTouchLocked: isTouchLocked, isStopping: isPendingStop)
    }

    mutating func beginPendingStop(isTouchLocked: Bool) -> Bool {
        guard isInteractive(isTouchLocked: isTouchLocked) else { return false }
        phase = .pendingStop
        return true
    }

    mutating func completePendingStop(isTouchLocked: Bool) -> Bool {
        guard phase == .pendingStop else { return false }
        if isTouchLocked {
            phase = .idle
            return false
        }
        return true
    }

    mutating func cancelPending() {
        phase = .idle
    }

    mutating func resetAfterCancel() {
        phase = .idle
    }
}

/// Pure touch-lock hold and accessible-unlock controller.
nonisolated struct TouchLockHoldController: Equatable, Sendable {
    static let holdDuration: TimeInterval = 1.2

    private(set) var isLocked: Bool = false
    private(set) var isHolding: Bool = false
    private(set) var progress: Double = 0

    mutating func lock() {
        isLocked = true
        isHolding = false
        progress = 0
    }

    mutating func beginHold() -> Bool {
        guard isLocked, !isHolding else { return false }
        isHolding = true
        progress = 0
        return true
    }

    mutating func tick(elapsed: TimeInterval) -> Bool {
        guard isLocked, isHolding else { return false }
        let clamped = elapsed.isFinite ? max(0, elapsed) : 0
        progress = min(clamped / Self.holdDuration, 1.0)
        guard clamped >= Self.holdDuration else { return false }
        isLocked = false
        isHolding = false
        progress = 0
        return true
    }

    mutating func cancelHold() {
        isHolding = false
        progress = 0
    }

    mutating func unlockViaAccessibility() -> Bool {
        guard isLocked else { return false }
        isLocked = false
        isHolding = false
        progress = 0
        return true
    }
}

/// Ordered map status pills and Live chip for `ActiveRideMapStatusColumn` (§15).
nonisolated struct ActiveRideMapStatusModel: Equatable, Sendable {
    nonisolated enum Style: Equatable, Sendable {
        case neutral
        case caution
        case error
        case highlight
        case success
    }

    nonisolated struct Pill: Equatable, Sendable {
        let id: String
        let text: String
        let systemImage: String
        let style: Style
        let accessibilityLabel: String?
        let gpsSignal: RideHudMetrics.GpsSignal?
        let isBlinking: Bool
        let isSlashed: Bool
        let isIconOnly: Bool

        init(
            id: String,
            text: String,
            systemImage: String,
            style: Style,
            accessibilityLabel: String?,
            gpsSignal: RideHudMetrics.GpsSignal? = nil,
            isBlinking: Bool = false,
            isSlashed: Bool = false,
            isIconOnly: Bool = false
        ) {
            self.id = id
            self.text = text
            self.systemImage = systemImage
            self.style = style
            self.accessibilityLabel = accessibilityLabel
            self.gpsSignal = gpsSignal
            self.isBlinking = isBlinking
            self.isSlashed = isSlashed
            self.isIconOnly = isIconOnly
        }
    }

    nonisolated struct LiveChipDisplay: Equatable, Sendable {
        let personaSystemImage: String?
        let ridersCount: Int?
        let watchersCount: Int?
        let fallbackText: String?
        let accessibilityLabel: String
    }

    let statusPills: [Pill]
    let liveChip: Pill?
    let liveChipDisplay: LiveChipDisplay?
    let powerSavePill: Pill?

    init(
        statusPills: [Pill],
        liveChip: Pill?,
        liveChipDisplay: LiveChipDisplay? = nil,
        powerSavePill: Pill?
    ) {
        self.statusPills = statusPills
        self.liveChip = liveChip
        self.liveChipDisplay = liveChipDisplay
        self.powerSavePill = powerSavePill
    }

    static func resolve(
        trackingState: TrackingState,
        gpsAccuracyMeters: Double?,
        isGpsLostWarningActive: Bool,
        timeSinceLastGps: TimeInterval,
        unit: UnitSystem,
        isAutoPaused: Bool,
        autoPauseEnabled: Bool,
        autoTripChainingEnabled: Bool,
        isCurrentRideAutoStarted: Bool,
        isOffline: Bool,
        groupPresenceShown: Bool,
        isLiveSharing: Bool,
        activeLiveViewers: Int,
        isPowerSaveActive: Bool,
        liveRideChipText: String? = nil,
        showBackToBroadcastPill: Bool = false,
        liveRidePersona: RidePersona? = nil,
        liveRideRiders: Int? = nil,
        liveRideWatchers: Int? = nil
    ) -> ActiveRideMapStatusModel {
        var pills: [Pill] = []

        if trackingState == .storageLow {
            pills.append(Pill(
                id: "storage_low",
                text: LocalizationHelper.localized("Storage low"),
                systemImage: "exclamationmark.triangle.fill",
                style: .error,
                accessibilityLabel: LocalizationHelper.localized("Storage almost full — free space to resume")
            ))
        } else if isGpsLostWarningActive || trackingState == .gpsLost {
            let seconds = max(1, Int(timeSinceLastGps))
            let lostText = seconds > 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
            pills.append(Pill(
                id: "gps_lost",
                text: LocalizationHelper.formatted("No GPS signal for %@", lostText),
                systemImage: "exclamationmark.triangle.fill",
                style: .error,
                accessibilityLabel: LocalizationHelper.localized("GPS signal lost")
            ))
        } else {
            pills.append(Pill(
                id: "gps_accuracy",
                text: "GPS",
                systemImage: "",
                style: .neutral,
                accessibilityLabel: RideHudMetrics.gpsAccuracyLabel(gpsAccuracyMeters, unit: unit),
                gpsSignal: RideHudMetrics.gpsSignal(gpsAccuracyMeters)
            ))
        }

        if isAutoPaused {
            pills.append(Pill(
                id: "auto_paused",
                text: "",
                systemImage: "pause.fill",
                style: .highlight,
                accessibilityLabel: LocalizationHelper.localized("Auto Paused"),
                isBlinking: true,
                isIconOnly: true
            ))
        } else if trackingState == .paused {
            pills.append(Pill(
                id: "paused",
                text: "",
                systemImage: "pause.fill",
                style: .highlight,
                accessibilityLabel: LocalizationHelper.localized("Paused"),
                isBlinking: true,
                isIconOnly: true
            ))
        }

        pills.append(Pill(
            id: "hands_free",
            text: "",
            systemImage: "scope",
            style: isCurrentRideAutoStarted ? .highlight : .neutral,
            accessibilityLabel: autoTripChainingEnabled
                ? LocalizationHelper.localized("Hands-free")
                : "\(LocalizationHelper.localized("Hands-free")), \(LocalizationHelper.localized("Off"))",
            isSlashed: !autoTripChainingEnabled,
            isIconOnly: true
        ))

        if isOffline && !groupPresenceShown {
            pills.append(Pill(
                id: "offline_shield",
                text: LocalizationHelper.localized("Offline shield"),
                systemImage: "shield.checkered",
                style: .success,
                accessibilityLabel: nil
            ))
        }

        let trimmedChipText = liveRideChipText?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasChipText = trimmedChipText.map { !$0.isEmpty } ?? false
        let normalizedRiders = (liveRideRiders ?? 0) > 0 ? liveRideRiders : nil
        let normalizedWatchers: Int? = {
            if let liveRideWatchers, liveRideWatchers > 0 { return liveRideWatchers }
            if isLiveSharing && activeLiveViewers > 0 { return activeLiveViewers }
            return nil
        }()
        let hasStructuredCounts = liveRideRiders != nil || liveRideWatchers != nil

        let liveChip: Pill?
        let liveChipDisplay: LiveChipDisplay?
        if hasStructuredCounts || hasChipText || isLiveSharing {
            let accessibilityText: String
            if let trimmedChipText, !trimmedChipText.isEmpty {
                accessibilityText = trimmedChipText
            } else if hasStructuredCounts {
                let base = LocalizationHelper.localized("Live sharing")
                var parts: [String] = []
                if let r = normalizedRiders { parts.append("\(r)") }
                if let w = normalizedWatchers { parts.append("\(w)") }
                accessibilityText = parts.isEmpty ? base : "\(base) · \(parts.joined(separator: " · "))"
            } else {
                let base = LocalizationHelper.localized("Live sharing")
                accessibilityText = activeLiveViewers > 0 ? "\(base) · \(activeLiveViewers)" : base
            }

            liveChip = Pill(
                id: (hasChipText || hasStructuredCounts) ? "live_ride" : "live_sharing",
                text: accessibilityText,
                systemImage: "antenna.radiowaves.left.and.right",
                style: .highlight,
                accessibilityLabel: accessibilityText
            )
            let fallbackText: String? = (normalizedRiders != nil || normalizedWatchers != nil)
                ? nil
                : (hasChipText ? trimmedChipText : nil)
            liveChipDisplay = LiveChipDisplay(
                personaSystemImage: normalizedRiders != nil ? (liveRidePersona ?? .walk).systemImage : nil,
                ridersCount: normalizedRiders,
                watchersCount: normalizedWatchers,
                fallbackText: fallbackText,
                accessibilityLabel: accessibilityText
            )
        } else {
            liveChip = nil
            liveChipDisplay = nil
        }

        let powerSavePill: Pill? = (isLiveSharing || hasChipText || hasStructuredCounts) && isPowerSaveActive
            ? Pill(
                id: "power_saving",
                text: LocalizationHelper.localized("Power Saving"),
                systemImage: "battery.25",
                style: .caution,
                accessibilityLabel: LocalizationHelper.localized("Power saving mode active, location updates spaced out to conserve battery")
            )
            : nil

        return ActiveRideMapStatusModel(
            statusPills: pills,
            liveChip: liveChip,
            liveChipDisplay: liveChipDisplay,
            powerSavePill: powerSavePill
        )
    }
}
