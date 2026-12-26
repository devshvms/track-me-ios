import Foundation

// TASK-458 / SCOPE_1.9.8 §16: Postcards v1, mirroring Android #92/#93 (`Postcards`, `PostcardStore`).
// One postcard per TrackMe World checkpoint. Unlocks are always derived from progress, so a
// reinstall or a new phone gets the same postcards back; only "seen", the first unlock date and
// the cached pictures live on the device. Imaginary places only: no rider name, no coordinates,
// no real place names anywhere on a postcard.

/// One checkpoint's postcard, derived from progress.
nonisolated struct PostcardState: Equatable, Hashable, Identifiable, Sendable {
    let index: Int
    let id: String
    let thresholdMinutes: Double
    let unlocked: Bool
    let seen: Bool
    let unlockDate: Date?
    /// The first locked one: the album shows how close it is.
    let isNext: Bool
    let minutesToGo: Int
    /// 0...1 from the previous checkpoint to this one (1 when unlocked, 0 when further on).
    let progressToNext: Double

    /// "Postcard 5 of 23" counts from 1.
    var number: Int { index + 1 }
}

enum Postcards {
    static let shareLink = "https://trackme.shvms.in/get?utm_campaign=postcard"
    /// The world draws the picture at this size (4:5, like the share cards' picture area).
    static let snapshotWidth = 720
    static let snapshotHeight = 900
    /// The framed postcard's size: today's share card size, so sharing works the same way.
    static let framedWidth: CGFloat = 1080
    static let framedHeight: CGFloat = 1350

    static func derive(
        checkpoints: [WorldCatalog.Checkpoint],
        progressMinutes: Double,
        seenIds: Set<String>,
        unlockDates: [String: Date] = [:]
    ) -> [PostcardState] {
        let minutes = progressMinutes.isFinite && progressMinutes > 0 ? progressMinutes : 0
        let nextIndex = checkpoints.firstIndex { $0.minutes > minutes }
        let previousThreshold: Double = nextIndex.flatMap { $0 > 0 ? checkpoints[$0 - 1].minutes : nil } ?? 0

        return checkpoints.enumerated().map { offset, checkpoint in
            let unlocked = checkpoint.minutes <= minutes
            let isNext = offset == nextIndex
            let span = max(1, checkpoint.minutes - previousThreshold)
            let fraction: Double
            if unlocked {
                fraction = 1
            } else if isNext {
                fraction = min(max((minutes - previousThreshold) / span, 0), 1)
            } else {
                fraction = 0
            }
            let toGo = unlocked ? 0 : max(0, Int((checkpoint.minutes - minutes).rounded(.up)))
            // The first checkpoint (0 min) is unlocked from day 0, without a "New postcard" dot.
            let seen = seenIds.contains(checkpoint.id) || (offset == 0 && checkpoint.minutes == 0)
            return PostcardState(
                index: offset,
                id: checkpoint.id,
                thresholdMinutes: checkpoint.minutes,
                unlocked: unlocked,
                seen: seen,
                unlockDate: unlocked ? unlockDates[checkpoint.id] : nil,
                isNext: isNext,
                minutesToGo: toGo,
                progressToNext: fraction
            )
        }
    }

    static func unseenUnlocked(_ states: [PostcardState]) -> [PostcardState] {
        states.filter { $0.unlocked && !$0.seen }
    }

    static func unlockedCount(_ states: [PostcardState]) -> Int {
        states.filter(\.unlocked).count
    }

    // MARK: Strings (STRINGS_1.9.8_POSTCARDS.md, all 7 languages in Localizable.xcstrings)

    static func nameKey(_ id: String) -> String { "checkpoint_\(id)" }

    static func name(_ id: String) -> String {
        let key = nameKey(id)
        let value = LocalizationHelper.localized(key)
        return value == key ? id : value
    }

    static func lineKey(_ id: String) -> String { "postcardLine_\(id)" }

    /// Short line under the place name on the open card and shared image (shvm 26 Dec 21:36).
    static func line(_ id: String) -> String {
        let key = lineKey(id)
        let value = LocalizationHelper.localized(key)
        return value == key ? "" : value
    }

    /// Italic for en/es/fr/de; upright for hi/ja/zh (script-checked so in-app picker overrides work).
    static func isItalicLine(_ line: String, locale: Locale = LocalizationHelper.selectedLocale) -> Bool {
        if line.unicodeScalars.contains(where: { scalar in
            (0x0900...0x097F).contains(scalar.value)
                || (0x3040...0x9FFF).contains(scalar.value)
                || (0xFF00...0xFFEF).contains(scalar.value)
        }) {
            return false
        }
        let code = locale.language.languageCode?.identifier.lowercased() ?? ""
        return !["hi", "ja", "zh"].contains(code)
    }

    static func countText(_ state: PostcardState, total: Int) -> String {
        LocalizationHelper.formatted("postcardCount", state.number, total)
    }

    static func lockedAccessibilityLabel(_ state: PostcardState) -> String {
        LocalizationHelper.formatted("postcardLockedA11y", state.number)
    }

    /// Walk → walk, Run → run, Cycle and Bike → ride, Car → drive (as Live ride wording, §14).
    static func passedKey(for persona: RidePersona) -> String {
        switch persona {
        case .walk: return "postcardPassedWalk"
        case .run: return "postcardPassedRun"
        case .carDrive: return "postcardPassedDrive"
        case .cycling, .bikeDrive, .auto: return "postcardPassedRide"
        }
    }

    static func passedText(persona: RidePersona, checkpointId: String) -> String {
        LocalizationHelper.formatted(passedKey(for: persona), name(checkpointId))
    }

    /// The unlock date in the phone's locale format ("25 Dec 2026", "26.12.2026"…).
    /// Short day and month, no year, as on the board ("Dec 25" in en-US, "25 Dec" in en-GB).
    static func dateText(_ date: Date, locale: Locale, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter.string(from: date)
    }
}

extension HomeViewTelemetry {
    /// §7 / §16: only the checkpoint's index, nothing else.
    nonisolated static func postcardViewed(checkpointIndex: Int) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "postcard_viewed", properties: ["checkpoint_index": String(checkpointIndex)])
    }

    nonisolated static func postcardShared(checkpointIndex: Int) -> HomeViewTelemetryEvent {
        HomeViewTelemetryEvent(name: "postcard_shared", properties: ["checkpoint_index": String(checkpointIndex)])
    }
}
