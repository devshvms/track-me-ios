import Foundation

// TASK-456 (1.9.8 spike, draft only): the iOS side of the SCOPE_1.9.8 §4 bridge contract.
// The contract is identical on Android (TASK-455); change it only through a product note.
//
// Names (ruled 24 Dec, SCOPE_1.9.8 §4): the world exposes its API on `window.TrackMeWorld` and
// posts every message as `window.TrackMeHost.postMessage(JSON.stringify(msg))`. On iOS a
// document-start user script maps `TrackMeHost` onto the `trackmeHost` message handler, so the
// world code never checks the platform.

/// Quality the host asks for in `init`.
enum WorldQuality: String, CaseIterable {
    case auto, low, medium, high
}

/// Tier the world reports in `ready` and `tier`.
enum WorldTier: String, CaseIterable {
    case low, medium, high
}

/// Camera presets for `camera`.
enum WorldCameraPreset: String, CaseIterable {
    case home, bird, world, summit
}

/// Arguments of `init`.
struct WorldInitOptions: Equatable {
    var dpr: Double
    var quality: WorldQuality
    var reduceMotion: Bool
    /// App language code, e.g. "en", "de", "hi".
    var lang: String
    /// TASK-460 string keys, already resolved by the host in the app language.
    var strings: [String: String]
    /// The world data JSON (checkpoints, regions), passed through unchanged.
    var data: Data
}

/// Host → world calls (§4). Each call is idempotent on the world side.
enum WorldCommand: Equatable {
    case initialize(WorldInitOptions)
    case setProgress(minutes: Int, glowFromMinutes: Int?)
    case setSeason(country: String, month: Int)
    case setTime(hour: Double)
    /// 1.9.8 always sends an empty list (community is phase 2).
    case setPeers
    case camera(WorldCameraPreset)
    case pause
    case resume
    /// With `checkpoint` (a checkpoint id), the world frames that place for the shot (place in the
    /// middle, sky in the top fifth), then puts its camera back (§16, Postcards).
    case snapshot(width: Int, height: Int, checkpoint: String? = nil)
    case replayTrip(fromMinutes: Int, toMinutes: Int)

    enum EncodingError: Error, Equatable {
        case invalidWorldData
        case nonFiniteNumber
    }

    /// The JavaScript function the call maps to.
    var functionName: String {
        switch self {
        case .initialize: return "init"
        case .setProgress: return "setProgress"
        case .setSeason: return "setSeason"
        case .setTime: return "setTime"
        case .setPeers: return "setPeers"
        case .camera: return "camera"
        case .pause: return "pause"
        case .resume: return "resume"
        case .snapshot: return "snapshot"
        case .replayTrip: return "replayTrip"
        }
    }

    /// `snapshot` returns a Promise; run it with `callAsyncJavaScript` and `return await`.
    var returnsPromise: Bool {
        if case .snapshot = self { return true }
        return false
    }

    /// The call as a JavaScript expression. Arguments are JSON-encoded (sorted keys), never
    /// spliced in as text, so host strings can't break out of the call.
    func javaScript(namespace: String = WorldBridge.namespace) throws -> String {
        let target = "window.\(namespace).\(functionName)"
        guard let argument = try argumentObject() else { return "\(target)()" }
        let json = try JSONSerialization.data(
            withJSONObject: argument,
            options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
        )
        return "\(target)(\(String(decoding: json, as: UTF8.self)))"
    }

    private func argumentObject() throws -> Any? {
        switch self {
        case .initialize(let options):
            guard let data = try? JSONSerialization.jsonObject(with: options.data, options: [.fragmentsAllowed]),
                  data is [String: Any] || data is [Any] else {
                throw EncodingError.invalidWorldData
            }
            guard options.dpr.isFinite, options.dpr > 0 else { throw EncodingError.nonFiniteNumber }
            return [
                "dpr": options.dpr,
                "quality": options.quality.rawValue,
                "reduceMotion": options.reduceMotion,
                "lang": options.lang,
                "strings": options.strings,
                "data": data,
            ] as [String: Any]
        case .setProgress(let minutes, let glowFromMinutes):
            var argument: [String: Any] = ["minutes": max(0, minutes)]
            if let glowFromMinutes {
                argument["glowFromMinutes"] = min(max(0, glowFromMinutes), max(0, minutes))
            }
            return argument
        case .setSeason(let country, let month):
            return ["country": country.uppercased(), "month": min(max(0, month), 11)] as [String: Any]
        case .setTime(let hour):
            guard hour.isFinite else { throw EncodingError.nonFiniteNumber }
            return ["hour": min(max(0, hour), 24)]
        case .setPeers:
            return [Any]()
        case .camera(let preset):
            return ["preset": preset.rawValue]
        case .pause, .resume:
            return nil
        case .snapshot(let width, let height, let checkpoint):
            var argument: [String: Any] = ["w": min(max(1, width), 4096), "h": min(max(1, height), 4096)]
            if let checkpoint = checkpoint?.trimmingCharacters(in: .whitespacesAndNewlines), !checkpoint.isEmpty {
                argument["checkpoint"] = checkpoint
            }
            return argument
        case .replayTrip(let fromMinutes, let toMinutes):
            let from = max(0, fromMinutes)
            return ["fromMinutes": from, "toMinutes": max(from, toMinutes)]
        }
    }
}

/// World → host messages (§4), one JSON channel of `{type, ...}` objects.
enum WorldEvent: Equatable {
    case ready(firstFrameMs: Int, tier: WorldTier)
    case tier(WorldTier, fpsMedian: Double, reason: String)
    case checkpointTap(id: String)
    case crossed(ids: [String])
    case contextLost
    case contextRestored
    /// The host switches to the 2.5D fallback.
    case error(code: String)
    /// The page drew a frame after the host asked (`WorldBridge.confirmFrameSource`): it is alive.
    case hostFrame

    /// Decodes a `WKScriptMessage.body`: a dictionary, or a JSON string of one.
    /// Returns nil for anything malformed or for a type this build doesn't know, so a newer
    /// world module never crashes an older host.
    static func decode(_ body: Any) -> WorldEvent? {
        let object: [String: Any]
        if let dictionary = body as? [String: Any] {
            object = dictionary
        } else if let text = body as? String,
                  let parsed = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] {
            object = parsed
        } else {
            return nil
        }
        guard let type = object["type"] as? String else { return nil }

        switch type {
        case "ready":
            guard let ms = number(object["firstFrameMs"]), ms >= 0,
                  let tier = (object["tier"] as? String).flatMap(WorldTier.init(rawValue:)) else { return nil }
            return .ready(firstFrameMs: Int(ms.rounded()), tier: tier)
        case "tier":
            guard let tier = (object["tier"] as? String).flatMap(WorldTier.init(rawValue:)),
                  let fps = number(object["fpsMedian"]) else { return nil }
            return .tier(tier, fpsMedian: fps, reason: object["reason"] as? String ?? "")
        case "checkpointTap":
            guard let id = object["id"] as? String, !id.isEmpty else { return nil }
            return .checkpointTap(id: id)
        case "crossed":
            guard let ids = object["ids"] as? [String] else { return nil }
            return .crossed(ids: ids)
        case "contextLost":
            return .contextLost
        case "contextRestored":
            return .contextRestored
        case "error":
            return .error(code: object["code"] as? String ?? "unknown")
        case "hostFrame":
            return .hostFrame
        default:
            return nil
        }
    }

    private static func number(_ value: Any?) -> Double? {
        // JSON booleans arrive as NSNumber too; don't read them as numbers.
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        let double = value.doubleValue
        return double.isFinite ? double : nil
    }
}

enum WorldBridge {
    /// Global object the world module exposes its API on.
    static let namespace = "TrackMeWorld"
    /// Global object the world posts its messages through, on both platforms.
    static let hostObjectName = "TrackMeHost"
    /// `WKUserContentController` message handler behind `window.TrackMeHost` on iOS.
    static let messageHandlerName = "trackmeHost"

    /// Runs at document start, before the world's script, so `TrackMeHost` exists when it loads.
    /// Android gets the same object from `addJavascriptInterface(bridge, "TrackMeHost")`.
    static let hostShimSource = """
    window.\(hostObjectName) = Object.freeze({ postMessage: function (s) { window.webkit.messageHandlers.\(messageHandlerName).postMessage(s); } });
    """

    /// Asks the page to prove it can still draw: it answers `hostFrame` after two animation
    /// frames. A web content process that died or froze while the phone slept never answers.
    /// The same call as Android's `WorldBridge.confirmFrame()`.
    static let confirmFrameSource =
        "requestAnimationFrame(() => requestAnimationFrame(() => \(hostObjectName).postMessage('{\"type\":\"hostFrame\"}')))"
}
