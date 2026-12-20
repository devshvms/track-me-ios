import Foundation
import CoreLocation

/**
 * TASK-369: Spatial-temporal dwell detector and continuous trip chaining engine.
 *
 * Solves the critical drop-off gap where riders start a ride but forget to tap "End Ride"
 * upon reaching their destination, leaving recordings running for hours indoors.
 *
 * iOS Core Invariants:
 * 1. Dwell Anchor: When speed drops below stationary threshold (< 3.6 km/h / 1.0 m/s)
 *    for >= 45 seconds, a spatial anchor (lat, lng, anchorTimestamp) is dropped.
 * 2. Bounding Geofence (R <= 75m): Indoor pacing between rooms in an apartment/office
 *    and multipath GPS drift remain within 75m of the anchor. As long as displacement <= 75m,
 *    the rider is classified as DWELLED, suppressing false movement.
 * 3. Auto-End: When dwell duration reaches dwellTimeout (e.g. 5m, 10m, 15m),
 *    triggers AUTO_END. Prunes trailing dwell points back to anchorTimestamp so metrics
 *    (duration, average speed, splits) reflect actual transit.
 * 4. Trip Chaining & Breakout: In standby, when distance > 150m and speed indicates
 *    sustained movement (> 8 km/h cycling, > 20 km/h vehicle, > 4.5 km/h run for >= 20s),
 *    triggers AUTO_START for the next trip.
 */
public enum DwellState: Equatable {
    case activeTracking
    case dwelling
    case tripAutoEnded
    case standbyWaitingForNextTrip
}

public struct DwellEvaluationResult: Equatable {
    public let state: DwellState
    public let shouldAutoEndRide: Bool
    public let autoEndTimestamp: Date?
    public let shouldPruneTrailingPoints: Bool
    public let shouldAutoStartNextRide: Bool
    public let autoStartTimestamp: Date?
    public let shouldStopStandby: Bool
    public let dwellAnchorCoordinate: CLLocationCoordinate2D?
    public let currentDwellDuration: TimeInterval
    public let distanceFromAnchorMeters: Double

    public init(
        state: DwellState,
        shouldAutoEndRide: Bool = false,
        autoEndTimestamp: Date? = nil,
        shouldPruneTrailingPoints: Bool = false,
        shouldAutoStartNextRide: Bool = false,
        autoStartTimestamp: Date? = nil,
        shouldStopStandby: Bool = false,
        dwellAnchorCoordinate: CLLocationCoordinate2D? = nil,
        currentDwellDuration: TimeInterval = 0.0,
        distanceFromAnchorMeters: Double = 0.0
    ) {
        self.state = state
        self.shouldAutoEndRide = shouldAutoEndRide
        self.autoEndTimestamp = autoEndTimestamp
        self.shouldPruneTrailingPoints = shouldPruneTrailingPoints
        self.shouldAutoStartNextRide = shouldAutoStartNextRide
        self.autoStartTimestamp = autoStartTimestamp
        self.shouldStopStandby = shouldStopStandby
        self.dwellAnchorCoordinate = dwellAnchorCoordinate
        self.currentDwellDuration = currentDwellDuration
        self.distanceFromAnchorMeters = distanceFromAnchorMeters
    }

    public static func == (lhs: DwellEvaluationResult, rhs: DwellEvaluationResult) -> Bool {
        return lhs.state == rhs.state &&
            lhs.shouldAutoEndRide == rhs.shouldAutoEndRide &&
            lhs.autoEndTimestamp == rhs.autoEndTimestamp &&
            lhs.shouldPruneTrailingPoints == rhs.shouldPruneTrailingPoints &&
            lhs.shouldAutoStartNextRide == rhs.shouldAutoStartNextRide &&
            lhs.autoStartTimestamp == rhs.autoStartTimestamp &&
            lhs.shouldStopStandby == rhs.shouldStopStandby &&
            lhs.dwellAnchorCoordinate?.latitude == rhs.dwellAnchorCoordinate?.latitude &&
            lhs.dwellAnchorCoordinate?.longitude == rhs.dwellAnchorCoordinate?.longitude &&
            abs(lhs.currentDwellDuration - rhs.currentDwellDuration) < 0.001 &&
            abs(lhs.distanceFromAnchorMeters - rhs.distanceFromAnchorMeters) < 0.001
    }
}

public final class DwellDetector {
    nonisolated deinit {}

    public var isAutoTripChainingEnabled: Bool
    public var autoEndDwellMinutes: Int
    public var isAutoEndCropDwellEnabled: Bool
    public var stationarySpeedThresholdKmh: Double
    public var dwellAnchorRadiusMeters: Double
    public var breakoutRadiusMeters: Double
    public var breakoutSpeedThresholdKmh: Double
    public var stationaryConfirmationDuration: TimeInterval
    public var breakoutConfirmationDuration: TimeInterval
    public var maxStandbyWindow: TimeInterval
    public var maxAnchorAccuracyMeters: Double
    // TASK-425 (R6): walk/run standby departure gate strictly behind `rx_walk_departure` (default off)
    public var isWalkDepartureEnabled: Bool = false
    public var isFootPersona: Bool = false
    public var walkBreakoutRadiusMeters: Double = 50.0
    public var walkBreakoutSpeedThresholdKmh: Double = 3.2
    public var walkBreakoutConfirmationDuration: TimeInterval = 15.0
    // TASK-425 (G8): optional split overrides (fall back to legacy `isAutoTripChainingEnabled` when nil)
    public var autoCompleteEnabledOverride: Bool? = nil
    public var standbyAutoStartEnabledOverride: Bool? = nil

    private var effectiveAutoCompleteEnabled: Bool {
        autoCompleteEnabledOverride ?? isAutoTripChainingEnabled
    }

    private var effectiveStandbyAutoStartEnabled: Bool {
        standbyAutoStartEnabledOverride ?? isAutoTripChainingEnabled
    }

    public private(set) var state: DwellState = .activeTracking

    private var lowSpeedStartDate: Date?
    private var anchorCoordinate: CLLocationCoordinate2D?
    private var anchorTimestamp: Date?
    private var breakoutStartDate: Date?

    public init(
        isAutoTripChainingEnabled: Bool = false,
        autoEndDwellMinutes: Int = 10,
        isAutoEndCropDwellEnabled: Bool = true,
        stationarySpeedThresholdKmh: Double = 3.6,
        dwellAnchorRadiusMeters: Double = 75.0,
        breakoutRadiusMeters: Double = 150.0,
        breakoutSpeedThresholdKmh: Double = 8.0,
        stationaryConfirmationDuration: TimeInterval = 45.0,
        breakoutConfirmationDuration: TimeInterval = 20.0,
        maxStandbyWindow: TimeInterval = 2 * 3600,
        maxAnchorAccuracyMeters: Double = 60.0
    ) {
        self.isAutoTripChainingEnabled = isAutoTripChainingEnabled
        self.autoEndDwellMinutes = autoEndDwellMinutes
        self.isAutoEndCropDwellEnabled = isAutoEndCropDwellEnabled
        self.stationarySpeedThresholdKmh = stationarySpeedThresholdKmh
        self.dwellAnchorRadiusMeters = dwellAnchorRadiusMeters
        self.breakoutRadiusMeters = breakoutRadiusMeters
        self.breakoutSpeedThresholdKmh = breakoutSpeedThresholdKmh
        self.stationaryConfirmationDuration = stationaryConfirmationDuration
        self.breakoutConfirmationDuration = breakoutConfirmationDuration
        self.maxStandbyWindow = maxStandbyWindow
        self.maxAnchorAccuracyMeters = maxAnchorAccuracyMeters
    }

    public func reset() {
        state = .activeTracking
        lowSpeedStartDate = nil
        anchorCoordinate = nil
        anchorTimestamp = nil
        breakoutStartDate = nil
    }

    public func transitionToStandby(lastAnchorCoordinate: CLLocationCoordinate2D?, now: Date = Date()) {
        state = .standbyWaitingForNextTrip
        anchorCoordinate = lastAnchorCoordinate
        anchorTimestamp = now
        lowSpeedStartDate = nil
        breakoutStartDate = nil
    }

    private func isAccuracyAcceptable(_ horizontalAccuracy: CLLocationAccuracy?) -> Bool {
        guard let horizontalAccuracy else { return true }
        return horizontalAccuracy.isFinite && horizontalAccuracy >= 0 && horizontalAccuracy <= maxAnchorAccuracyMeters
    }

    public func evaluate(
        coordinate: CLLocationCoordinate2D,
        speedKmh: Double,
        now: Date = Date(),
        horizontalAccuracy: CLLocationAccuracy? = nil
    ) -> DwellEvaluationResult {
        let autoCompleteOn = effectiveAutoCompleteEnabled
        let standbyOn = effectiveStandbyAutoStartEnabled
        guard autoCompleteOn || standbyOn else {
            let wasStandby = state == .standbyWaitingForNextTrip
            reset()
            return DwellEvaluationResult(
                state: .activeTracking,
                shouldStopStandby: wasStandby
            )
        }

        let dwellTimeoutSeconds = Double(max(1, min(60, autoEndDwellMinutes))) * 60.0
        let hasGoodAccuracy = isAccuracyAcceptable(horizontalAccuracy)

        switch state {
        case .activeTracking:
            guard autoCompleteOn else {
                return DwellEvaluationResult(state: .activeTracking)
            }
            guard hasGoodAccuracy else {
                return DwellEvaluationResult(state: .activeTracking)
            }
            let isLowSpeed = speedKmh <= stationarySpeedThresholdKmh
            if isLowSpeed {
                let lowStart = lowSpeedStartDate ?? now
                if lowSpeedStartDate == nil {
                    lowSpeedStartDate = lowStart
                }
                let lowDuration = now.timeIntervalSince(lowStart)
                if lowDuration >= stationaryConfirmationDuration {
                    state = .dwelling
                    anchorCoordinate = coordinate
                    anchorTimestamp = lowStart
                    return DwellEvaluationResult(
                        state: .dwelling,
                        dwellAnchorCoordinate: coordinate,
                        currentDwellDuration: lowDuration,
                        distanceFromAnchorMeters: 0.0
                    )
                }
            } else {
                lowSpeedStartDate = nil
            }
            return DwellEvaluationResult(state: .activeTracking)

        case .dwelling:
            let aCoord = anchorCoordinate ?? coordinate
            let aTime = anchorTimestamp ?? now
            let dist = Self.computeDistanceMeters(from: aCoord, to: coordinate)

            if hasGoodAccuracy && dist > dwellAnchorRadiusMeters && speedKmh > stationarySpeedThresholdKmh {
                state = .activeTracking
                lowSpeedStartDate = nil
                anchorCoordinate = nil
                anchorTimestamp = nil
                return DwellEvaluationResult(
                    state: .activeTracking,
                    distanceFromAnchorMeters: dist
                )
            }

            let dwellDuration = now.timeIntervalSince(aTime)
            if dwellDuration >= dwellTimeoutSeconds {
                state = .tripAutoEnded
                return DwellEvaluationResult(
                    state: .tripAutoEnded,
                    shouldAutoEndRide: true,
                    autoEndTimestamp: aTime,
                    shouldPruneTrailingPoints: isAutoEndCropDwellEnabled,
                    dwellAnchorCoordinate: aCoord,
                    currentDwellDuration: dwellDuration,
                    distanceFromAnchorMeters: dist
                )
            }

            return DwellEvaluationResult(
                state: .dwelling,
                dwellAnchorCoordinate: aCoord,
                currentDwellDuration: dwellDuration,
                distanceFromAnchorMeters: dist
            )

        case .tripAutoEnded:
            return DwellEvaluationResult(
                state: .tripAutoEnded,
                autoEndTimestamp: anchorTimestamp
            )

        case .standbyWaitingForNextTrip:
            guard standbyOn else {
                reset()
                return DwellEvaluationResult(
                    state: .activeTracking,
                    shouldStopStandby: true
                )
            }
            if maxStandbyWindow > 0, let startedAt = anchorTimestamp,
               now.timeIntervalSince(startedAt) >= maxStandbyWindow {
                reset()
                return DwellEvaluationResult(
                    state: .activeTracking,
                    shouldStopStandby: true
                )
            }

            let aCoord = anchorCoordinate
            guard hasGoodAccuracy else {
                breakoutStartDate = nil
                return DwellEvaluationResult(
                    state: .standbyWaitingForNextTrip,
                    dwellAnchorCoordinate: aCoord
                )
            }

            let useWalkGate = isWalkDepartureEnabled && isFootPersona
            let effectiveRadius: Double
            if useWalkGate {
                let accPad = max(0.0, (horizontalAccuracy?.isFinite == true ? (horizontalAccuracy ?? 0.0) : 0.0)) * 1.5
                effectiveRadius = max(walkBreakoutRadiusMeters, accPad)
            } else {
                effectiveRadius = breakoutRadiusMeters
            }
            let effectiveSpeed = useWalkGate ? walkBreakoutSpeedThresholdKmh : breakoutSpeedThresholdKmh
            let effectiveConfirm = useWalkGate ? walkBreakoutConfirmationDuration : breakoutConfirmationDuration

            let dist: Double
            if let ac = aCoord {
                dist = Self.computeDistanceMeters(from: ac, to: coordinate)
            } else {
                dist = effectiveRadius + 1.0
            }

            let isMovingAway = dist > effectiveRadius && speedKmh >= effectiveSpeed
            if isMovingAway {
                let bStart = breakoutStartDate ?? now
                if breakoutStartDate == nil {
                    breakoutStartDate = bStart
                }
                let bDuration = now.timeIntervalSince(bStart)
                if bDuration >= effectiveConfirm {
                    state = .activeTracking
                    lowSpeedStartDate = nil
                    anchorCoordinate = nil
                    anchorTimestamp = nil
                    breakoutStartDate = nil
                    return DwellEvaluationResult(
                        state: .activeTracking,
                        shouldAutoStartNextRide: true,
                        autoStartTimestamp: bStart,
                        distanceFromAnchorMeters: dist
                    )
                }
            } else {
                breakoutStartDate = nil
            }

            return DwellEvaluationResult(
                state: .standbyWaitingForNextTrip,
                dwellAnchorCoordinate: aCoord,
                distanceFromAnchorMeters: dist
            )
        }
    }

    public static func computeDistanceMeters(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) -> Double {
        let loc1 = CLLocation(latitude: from.latitude, longitude: from.longitude)
        let loc2 = CLLocation(latitude: to.latitude, longitude: to.longitude)
        return loc1.distance(from: loc2)
    }
}
