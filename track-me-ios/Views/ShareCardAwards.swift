import Foundation

/// TASK-422: the awards a share card may carry, for `ShareCardFacts.badges`. The twin of Android's
/// `shareCardBadges`. Pass `EarnedAwards.shown`'s result: only claims the ride still supports, lead
/// first, so the card's default is the award Ride Details leads with (SCOPE_1.9.6 §4).
///
/// The same name, value and unit as Ride Details and My Progress (RIDE_EXPERIENCE_BRIEF §4). A record
/// names its figure and what it beat; a first 5 km or 10 km is its name, since the card shows the
/// distance. `ShareCardBadge.key` is the award's raw value, which `achievement_added_to_card` reports.
enum ShareCardAwards {
    static func badges(_ awards: [EarnedAchievement], unit: UnitSystem, localeCode: String? = nil) -> [ShareCardBadge] {
        awards.map { award in
            let name = cardName(award, localeCode: localeCode)
            return ShareCardBadge(
                key: award.type.rawValue,
                headline: award.type.isRecord ? "\(name) · \(AwardLine.figure(award.type, award.value, unit: unit))" : name,
                subline: award.previousBest.map {
                    String(format: LocalizationHelper.localized("Previous best %@", localeCode: localeCode),
                           AwardLine.figure(award.type, $0, unit: unit))
                }
            )
        }
    }

    /// The card's name for an award. A card has no "Earned on this run" heading above it, so the one
    /// award whose name doesn't say the activity, longest distance, names it ("Longest run"; SCOPE
    /// §11.4a). The other names already carry their own context.
    static func cardName(_ award: EarnedAchievement, localeCode: String? = nil) -> String {
        switch (award.type, award.persona) {
        case (.longestDistance, .run): return LocalizationHelper.localized("Longest run", localeCode: localeCode)
        case (.longestDistance, .walk): return LocalizationHelper.localized("Longest walk", localeCode: localeCode)
        default: return award.type.title(localeCode: localeCode)
        }
    }
}
