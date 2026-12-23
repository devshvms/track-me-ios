import Foundation

// TASK-456 (1.9.8 spike, draft only): everything the native HUD shows, as text, built from the
// progress model and TASK-460 strings in the app language. Pure, so it's tested without UI.

struct WorldHudContent: Equatable {
    struct Labels: Equatable {
        let history: String
        let groups: String
        let liveShare: String
        let community: String
        let settings: String
    }

    let levelIndex: Int
    let levelName: String
    /// "The Coast · 1 of 23"
    let levelSubtitle: String
    let weekDone: Int
    let weekGoal: Int
    /// "0/3"
    let weekRingText: String
    /// "this week"
    let weekLabel: String
    /// "NEXT CHECKPOINT", or the Summit's region name once every checkpoint is done.
    let nextKicker: String
    /// The next place, or "Launch to the next world" at the Summit.
    let nextTitle: String
    /// "10 min to go"; nil at the Summit.
    let nextDetail: String?
    /// How far along the current segment, 0...1 (the card's progress bar).
    let segmentFraction: Double
    /// "Next cairn in 20 min", only on long segments.
    let cairnLine: String?
    /// Read first by VoiceOver, before the HUD controls.
    let accessibilitySummary: String
    /// Watchers on Auto-notify; nil hides the badge.
    let liveShareBadge: Int?
    let liveShareBadgeAccessibility: String?
    let labels: Labels

    init(progress: WorldProgress, catalog: WorldCatalog, weekDone: Int, weekGoal: Int,
         autoNotifyWatchers: Int, localeCode: String? = nil) {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        func text(_ id: String) -> String { WorldStrings.text(id, localeCode: code) ?? id }
        func format(_ id: String, _ arguments: String...) -> String {
            String(format: text(id), locale: Locale(identifier: code), arguments: arguments.map { $0 as CVarArg })
        }
        let numbers = NumberFormatter()
        numbers.locale = Locale(identifier: code)
        numbers.numberStyle = .decimal
        numbers.maximumFractionDigits = 0
        func number(_ value: Int) -> String { numbers.string(from: NSNumber(value: value)) ?? "\(value)" }
        // Minutes still to go round up, so the card never says "0 min" before you arrive.
        func minutesToGo(_ value: Double) -> String { number(Int(value.rounded(.up))) }

        let goal = min(max(weekGoal, catalog.weeklyGoal.min), catalog.weeklyGoal.max)
        let done = max(0, weekDone)
        let levelName = text("gamificationLevel\(progress.level)")
        let regionName = text("world_region_\(progress.region)")

        levelIndex = max(0, progress.level - 1)
        self.levelName = levelName
        levelSubtitle = "\(regionName) · " + format("world_n_of_total", number(progress.checkpointsDone), number(progress.of))
        self.weekDone = done
        self.weekGoal = goal
        weekRingText = "\(number(done))/\(number(goal))"
        weekLabel = text("world_this_week")
        let weekSentenceTail = format("world_n_of_total", number(done), number(goal))

        if let next = progress.next, let toGo = progress.minutesToNext {
            let place = text("world_place_\(next)")
            nextKicker = text("world_next_checkpoint")
            nextTitle = place
            nextDetail = format("world_min_to_go", minutesToGo(toGo))
            let start = catalog.checkpoints.last { $0.id == progress.lastDone }?.minutes ?? 0
            let end = catalog.checkpoints.first { $0.id == next }?.minutes ?? progress.minutes
            segmentFraction = end > start ? min(max((progress.minutes - start) / (end - start), 0), 1) : 0
            accessibilitySummary = format("world_a11y_summary", levelName, regionName, place,
                                          minutesToGo(toGo), number(done), number(goal))
        } else {
            nextKicker = regionName
            nextTitle = text(progress.launchReady ? "world_launch_next" : "world_launch_locked")
            nextDetail = nil
            segmentFraction = 1
            // The draft summary assumes a next checkpoint; at the Summit say where you are instead.
            accessibilitySummary = "\(levelName), \(regionName). \(nextTitle). \(weekSentenceTail) \(weekLabel)."
        }
        cairnLine = progress.minutesToCairn.map { format("world_next_cairn", minutesToGo($0)) }

        let watchers = max(0, autoNotifyWatchers)
        liveShareBadge = watchers > 0 ? watchers : nil
        liveShareBadgeAccessibility = watchers > 0 ? format("world_auto_notify_badge_a11y", number(watchers)) : nil
        labels = Labels(
            history: text("navHistory"),
            groups: text("hub_groups"),
            liveShare: text("hub_live_share"),
            community: text("navCommunity"),
            settings: text("navSettings")
        )
    }
}
