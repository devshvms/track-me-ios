import Foundation

/// TASK-422: the `earnedAchievementsJson` column, shared byte-for-meaning with Android.
///
/// `{"schemaVersion":1,"awards":[{"type","persona","value","previousBest","earnedAt","isCurrentRecord"}]}`
///
/// Adding a type or a field keeps version 1. The version rises only when an old reader would
/// misunderstand the payload, so a higher version is neither shown nor overwritten.
nonisolated enum AchievementCodec {

    static let schemaVersion = 1

    /// Awards this build understands, in presentation order. Anything unreadable is left out. Includes
    /// types that are switched off; a surface shows only those in `AchievementType.evaluated`.
    static func decode(_ json: String?) -> [EarnedAchievement] {
        guard let root = parse(json), let version = root[Key.version] as? Int,
              (1...schemaVersion).contains(version) else { return [] }
        var seen = Set<AchievementType>()
        return awardObjects(root)
            .compactMap(decodeAward)
            .filter { seen.insert($0.type).inserted }
            .sorted { $0.type.presentationOrder < $1.type.presentationOrder }
    }

    /// The payload to store for `awards`, or nil when there is nothing to store.
    ///
    /// `existingJson` is what the row holds now. Only the `evaluated` types are replaced. Everything
    /// else is carried over untouched: types that are switched off, and types and fields written by a
    /// newer build. So neither a switch nor an older app can erase an award the rider has earned.
    static func encode(
        _ awards: [EarnedAchievement],
        evaluated: Set<AchievementType>,
        existingJson: String? = nil
    ) -> String? {
        var root = parse(existingJson) ?? [:]
        if let version = root[Key.version] as? Int, version > schemaVersion { return existingJson }

        let existing = awardObjects(root)
        var payload = awards
            .filter { evaluated.contains($0.type) }
            .sorted { $0.type.presentationOrder < $1.type.presentationOrder }
            .map { award in
                encodeAward(award, into: existing.first { $0[Key.type] as? String == award.type.rawValue } ?? [:])
            }
        payload += existing.filter { item in
            guard let type = (item[Key.type] as? String).flatMap(AchievementType.init(rawValue:)) else { return true }
            return !evaluated.contains(type)
        }

        root[Key.version] = schemaVersion
        root[Key.awards] = payload
        if payload.isEmpty && root.count == 2 { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else { return existingJson }
        return String(decoding: data, as: UTF8.self)
    }

    private static func encodeAward(_ award: EarnedAchievement, into existing: [String: Any]) -> [String: Any] {
        var item = existing
        item[Key.type] = award.type.rawValue
        item[Key.persona] = award.persona.rawValue
        item[Key.value] = award.value
        item[Key.earnedAt] = award.earnedAtEpochMillis
        item[Key.previousBest] = award.previousBest
        item[Key.current] = award.type.isRecord ? award.isCurrentRecord : nil
        return item
    }

    private static func decodeAward(_ item: [String: Any]) -> EarnedAchievement? {
        guard let type = (item[Key.type] as? String).flatMap(AchievementType.init(rawValue:)),
              let persona = (item[Key.persona] as? String).flatMap(RidePersona.init(rawValue:)),
              let value = positiveNumber(item[Key.value]),
              let earnedAt = (item[Key.earnedAt] as? NSNumber)?.int64Value else { return nil }
        let previousBest = positiveNumber(item[Key.previousBest])
        if type.isRecord && previousBest == nil { return nil }
        return EarnedAchievement(
            type: type, persona: persona, value: value,
            previousBest: type.isRecord ? previousBest : nil,
            earnedAtEpochMillis: earnedAt,
            isCurrentRecord: type.isRecord && (item[Key.current] as? Bool ?? false)
        )
    }

    private static func parse(_ json: String?) -> [String: Any]? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func awardObjects(_ root: [String: Any]) -> [[String: Any]] {
        (root[Key.awards] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    private static func positiveNumber(_ value: Any?) -> Double? {
        guard let number = (value as? NSNumber)?.doubleValue, number.isFinite, number > 0 else { return nil }
        return number
    }

    private enum Key {
        static let version = "schemaVersion"
        static let awards = "awards"
        static let type = "type"
        static let persona = "persona"
        static let value = "value"
        static let previousBest = "previousBest"
        static let earnedAt = "earnedAt"
        static let current = "isCurrentRecord"
    }
}
