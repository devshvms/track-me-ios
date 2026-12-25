import Foundation

/// The recap's four events (SCOPE_1.9.8 §13): enums only, no places, no km, no coordinates. Same
/// names and values as Android's `AnalyticsManager.trackRecapVideo*` (#87). `TelemetryManager`
/// sends them only with the analytics switch on.
nonisolated struct RecapTelemetryEvent: Equatable, Sendable {
    let name: String
    let properties: [String: String]
}

nonisolated enum RecapTelemetry {
    enum Source: String, Sendable { case history, worldHub = "world_hub", notification }
    enum ExportResult: String, Sendable { case success, cancelled, failed }
    enum ShareTarget: String, Sendable { case instagram, whatsapp, other, saved }

    static func ready(_ period: RecapPeriod) -> RecapTelemetryEvent {
        RecapTelemetryEvent(name: "recap_ready", properties: ["period": period.rawValue])
    }

    static func opened(_ period: RecapPeriod, source: Source) -> RecapTelemetryEvent {
        RecapTelemetryEvent(name: "recap_opened", properties: ["period": period.rawValue, "source": source.rawValue])
    }

    static func exported(_ period: RecapPeriod, durationSeconds: Double, result: ExportResult) -> RecapTelemetryEvent {
        RecapTelemetryEvent(name: "recap_exported", properties: [
            "period": period.rawValue,
            "duration_bucket": durationBucket(durationSeconds),
            "result": result.rawValue,
        ])
    }

    static func shared(_ period: RecapPeriod, target: ShareTarget) -> RecapTelemetryEvent {
        RecapTelemetryEvent(name: "recap_shared", properties: ["period": period.rawValue, "target": target.rawValue])
    }

    /// The video's length as a bucket, never the number (a recap is at most 50 s).
    static func durationBucket(_ seconds: Double) -> String {
        switch seconds {
        case ..<15: return "lt15"
        case ..<30: return "15_30"
        case ..<45: return "30_45"
        default: return "45_50"
        }
    }
}
