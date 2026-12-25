import Foundation

// TASK-456 + TASK-459: picks the 2.5D fallback frame the live world would show now. Gemini
// renders the frames from the world bundle (track-me-web `world/fallback/ios/`, Web #26) with a
// manifest of the world's own season table, so Home picks the same season and day or night
// without the web view. Copied unchanged into `Resources/World/fallback/`.

/// `fallback-manifest.json`, version 1.
nonisolated struct WorldFallbackManifest: Decodable, Equatable {
    struct DayBounds: Decodable, Equatable {
        let sunriseHour: Double
        let sunsetHour: Double
    }

    struct Frames: Decodable, Equatable {
        let day: String
        let night: String
    }

    let version: Int
    /// Used for any country without its own row; the world gives those the northern seasons.
    let defaultCountry: String
    /// Country → the season id for each month, January first.
    let countries: [String: [String]]
    /// `default`, and `winter` for the winter seasons (`sky.js`: a season id containing "winter").
    let dayBounds: [String: DayBounds]
    let frames: [String: Frames]

    static func decode(_ data: Data) -> WorldFallbackManifest? {
        guard let manifest = try? JSONDecoder().decode(WorldFallbackManifest.self, from: data),
              manifest.version == 1 else { return nil }
        return manifest
    }

    /// The frame's file name for a country, a month (0–11) and a local hour (0–24), or nil when
    /// the manifest has no frame for it.
    func frameName(country: String, month: Int, hour: Double) -> String? {
        guard let seasons = countries[country.uppercased()] ?? countries[defaultCountry],
              seasons.indices.contains(month) else { return nil }
        let season = seasons[month]
        guard let frames = frames[season],
              let bounds = season.contains("winter") ? (dayBounds["winter"] ?? dayBounds["default"]) : dayBounds["default"]
        else { return nil }
        return hour >= bounds.sunriseHour && hour < bounds.sunsetHour ? frames.day : frames.night
    }
}

nonisolated enum WorldFallbackFrame {
    static let manifestName = "fallback-manifest"

    /// The bundled manifest. The synchronized group copies `fallback/` flat into the bundle;
    /// the subdirectory lookup covers a folder reference.
    static func manifest(bundle: Bundle = .main) -> WorldFallbackManifest? {
        guard let url = resourceURL(manifestName, ext: "json", bundle: bundle),
              let data = try? Data(contentsOf: url) else { return nil }
        return WorldFallbackManifest.decode(data)
    }

    /// The bundled frame the world would show at `now` for the phone's country, or nil.
    @MainActor
    static func url(now: Date, region: String?, calendar: Calendar = .current, bundle: Bundle = .main) -> URL? {
        guard let manifest = manifest(bundle: bundle) else { return nil }
        let parts = calendar.dateComponents([.month, .hour, .minute], from: now)
        let country = WorldClock.country(region: region, timeZone: calendar.timeZone)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        guard let name = manifest.frameName(country: country, month: (parts.month ?? 1) - 1, hour: hour) else { return nil }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        return resourceURL(base, ext: ext, bundle: bundle)
    }

    private static func resourceURL(_ name: String, ext: String, bundle: Bundle) -> URL? {
        bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: name, withExtension: ext, subdirectory: "fallback")
    }
}
