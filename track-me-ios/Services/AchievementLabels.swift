import Foundation

/// TASK-422: an award's name, as Ride Details, My Progress and the share card show it. The twin of
/// Android's `AchievementLabels`.
extension AchievementType {
    func title(localeCode: String? = nil) -> String {
        let key: String
        switch self {
        case .first10K: key = "First 10 km"
        case .first5K: key = "First 5 km"
        case .fastest5K: key = "Fastest 5 km"
        case .fastest1K: key = "Fastest 1 km"
        case .longestDistance: key = "Longest distance"
        case .longestMovingTime: key = "Longest moving time"
        }
        return LocalizationHelper.localized(key, localeCode: localeCode)
    }
}

extension RidePersona {
    /// The Ride Details heading. Nil for a persona that earns no awards.
    func earnedOnThisActivity(localeCode: String? = nil) -> String? {
        switch self {
        case .run: LocalizationHelper.localized("Earned on this run", localeCode: localeCode)
        case .walk: LocalizationHelper.localized("Earned on this walk", localeCode: localeCode)
        default: nil
        }
    }
}
