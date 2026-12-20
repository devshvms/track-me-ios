import Foundation
import SwiftData
import CoreLocation

/// TASK-418 / RIDE_EXPERIENCE_IMPLEMENTATION §1 — strict 3-way pause origin wire contract.
/// Only `"AUTO"` and `"MANUAL"` are persisted/synced; legacy or unrecognized values stay `nil` (`UNKNOWN`).
nonisolated enum PauseOriginWire {
    static let auto = "AUTO"
    static let manual = "MANUAL"

    static func normalize(_ raw: String?) -> String? {
        switch raw {
        case auto: return auto
        case manual: return manual
        default: return nil
        }
    }
}

@Model
final class GPSPoint {
    @Attribute(.unique) var id: UUID
    var latitude: Double
    var longitude: Double

    /// Presentation-only geometry emitted by Tracking V2. Raw latitude/longitude remain the
    /// immutable recording evidence used by GPX export, diagnostics and future reprocessing.
    var displayLatitude: Double? = nil
    var displayLongitude: Double? = nil

    var rawCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var coordinate: CLLocationCoordinate2D {
        guard let displayLatitude, let displayLongitude else { return rawCoordinate }
        let candidate = CLLocationCoordinate2D(
            latitude: displayLatitude,
            longitude: displayLongitude
        )
        return CLLocationCoordinate2DIsValid(candidate) ? candidate : rawCoordinate
    }
    var altitude: Double
    var accuracy: Double
    var speed: Double
    var timestamp: Date
    var isPaused: Bool
    /// TASK-418 / RIDE_EXPERIENCE_IMPLEMENTATION §1 — `"AUTO"`, `"MANUAL"`, or `nil` (legacy unknown).
    var pauseOrigin: String? = nil
    var cumulativeDistanceMeters: Double? = nil

    var normalizedPauseOrigin: String? { PauseOriginWire.normalize(pauseOrigin) }
    var isConfirmedAutoPause: Bool { isPaused && normalizedPauseOrigin == PauseOriginWire.auto }
    var isUnknownPauseOrigin: Bool { isPaused && normalizedPauseOrigin == nil }
    var isManualPauseBoundary: Bool { normalizedPauseOrigin == PauseOriginWire.manual }
    
    var ride: Ride?
    
    init(
        id: UUID = UUID(),
        latitude: Double,
        longitude: Double,
        altitude: Double,
        accuracy: Double,
        speed: Double,
        timestamp: Date,
        isPaused: Bool = false,
        pauseOrigin: String? = nil,
        displayLatitude: Double? = nil,
        displayLongitude: Double? = nil,
        ride: Ride? = nil
    ) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.displayLatitude = displayLatitude
        self.displayLongitude = displayLongitude
        self.altitude = altitude
        self.accuracy = accuracy
        self.speed = speed
        self.timestamp = timestamp
        self.isPaused = isPaused
        self.pauseOrigin = PauseOriginWire.normalize(pauseOrigin)
        self.ride = ride
    }
}
