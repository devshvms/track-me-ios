import Foundation

// TASK-460 inside TASK-456 (1.9.8 spike, draft only): World text for the HUD and for the world
// module's `init({strings})`. Keys are the TASK-460 ids from
// `.ai/context/home-world-1.9.8/world-data/strings.json`, identical on Android; values come from
// Localizable.xcstrings in the app language, so the in-app language picker applies.

enum WorldStrings {
    /// TASK-460 id → Localizable.xcstrings key. New World strings use a `World: ` prefix so a
    /// place name can never collide with another screen's string; "You" and "Walk" reuse the
    /// app's existing strings (the mode chip shows today's mode names).
    static let catalogKeys: [String: String] = [
        "world_place_marina": "World: Marina",
        "world_place_lighthouse": "World: Lighthouse",
        "world_place_park": "World: City Park",
        "world_place_oldtown": "World: Old Town",
        "world_place_gate": "World: City Gate",
        "world_place_sunflower": "World: Sunflower Fields",
        "world_place_windmill": "World: Old Windmill",
        "world_place_orchard": "World: Orchard",
        "world_place_bridge": "World: River Bridge",
        "world_place_millpond": "World: Mill Pond",
        "world_place_pines": "World: Pine Forest",
        "world_place_waterfall": "World: Waterfall",
        "world_place_fort": "World: Hilltop Fort",
        "world_place_canyon": "World: Red Canyon",
        "world_place_desertgate": "World: Desert Gate",
        "world_place_mesa": "World: Mesa Rock",
        "world_place_dryfalls": "World: Dry Falls",
        "world_place_camp": "World: Foothills Camp",
        "world_place_switchback": "World: Switchback Road",
        "world_place_eagle": "World: Eagle Pass",
        "world_place_glacier": "World: Glacier Lake",
        "world_place_ridge": "World: Ice Ridge",
        "world_place_summit": "World: Summit",
        "world_place_launch": "World: Launch Station",
        "world_region_coast": "World: The Coast",
        "world_region_plains": "World: The Plains",
        "world_region_valley": "World: River Valley",
        "world_region_desert": "World: Red Desert",
        "world_region_mountains": "World: High Mountains",
        "world_region_summit": "World: The Summit",
        "world_next_checkpoint": "World: NEXT CHECKPOINT",
        "world_min_to_go": "World: %1$@ min to go",
        "world_this_week": "World: this week",
        "hub_groups": "World: Groups",
        "hub_live_share": "World: Live share",
        "hub_mode_walk": "Walk",
        "world_you": "You",
        "world_n_of_total": "World: %1$@ of %2$@",
        "world_postcard_unlocked": "World: POSTCARD UNLOCKED",
        "world_launch_next": "World: Launch to the next world",
        "world_launch_locked": "World: Unlocks at the Summit",
        "world_coach_first_walk": "World: Walk %1$@ minutes to reach %2$@",
        "world_next_cairn": "World: Next cairn in %1$@ min",
        "world_on_the_way": "World: ON THE WAY TO",
        "world_fresh_start": "World: New week, fresh start",
        "world_week_resets": "World: Your weekly goal resets every Monday.",
        "world_map_view": "World: Map view",
        "world_auto_notify_badge_a11y": "World: %1$@ trusted watchers get an automatic alert",
        "world_a11y_summary": "World: %1$@, %2$@. Next: %3$@ in %4$@ minutes. %5$@ of %6$@ outings this week.",
    ]

    /// Ids the draft reuses from today's app (level names and navigation).
    static let reusedKeys: [String: String] = [
        "gamificationLevel1": "Starter",
        "gamificationLevel2": "Moving",
        "gamificationLevel3": "Regular",
        "gamificationLevel4": "Explorer",
        "gamificationLevel5": "Enduring",
        "gamificationLevel6": "Pathfinder",
        "navHistory": "History",
        "navCommunity": "Community",
        "navSettings": "Settings",
    ]

    /// App strings the native HUD shows but the world never needs, so `forWorld` leaves them out.
    static let hudKeys: [String: String] = [
        "hud_this_week": "This week",
        "hud_change_activity": "Change activity",
        "hud_last_trip_kicker": "World: Last trip · %1$@",
        "worldTryHome": "World: Try the 2027 home",
    ]

    /// One string in the app language (or `localeCode`), with iOS placeholders (`%1$@`).
    static func text(_ id: String, localeCode: String? = nil) -> String? {
        guard let key = catalogKeys[id] ?? reusedKeys[id] ?? hudKeys[id] else { return nil }
        return LocalizationHelper.localized(key, localeCode: localeCode)
    }

    /// Every World string, keyed by TASK-460 id, for `init({strings})`. Placeholders are sent as
    /// `%1$s` so the world module sees the same strings from both apps.
    static func forWorld(localeCode: String? = nil) -> [String: String] {
        var resolved: [String: String] = [:]
        for id in catalogKeys.keys.sorted() + reusedKeys.keys.sorted() {
            guard let value = text(id, localeCode: localeCode) else { continue }
            resolved[id] = value.replacingOccurrences(of: #"%(\d+)\$@"#, with: #"%$1\$s"#, options: .regularExpression)
        }
        return resolved
    }
}
