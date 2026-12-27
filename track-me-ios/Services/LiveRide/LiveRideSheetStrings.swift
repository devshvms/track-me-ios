import Foundation

/// TASK-468: the Live ride share and join sheets' text, from the LiveShare and LiveJoin boards
/// (`.ai/context/STRINGS_1.9.8_LIVE_RIDE.md`, Product, 26 Dec), all seven languages.
///
/// Unlike `LiveRideStrings`, the catalog keys here are the ids themselves, each with an `en`
/// value. Several English texts ("Watch", "Stop sharing", "Live", "Join and ride") already exist
/// in the catalog with other translations used by other screens, and an English-keyed entry can
/// hold only one of them.
///
/// Plurals are two entries, `<id>.one` and `<id>.other`, chosen by `pluralForm`. The catalog has
/// no plural variations anywhere else, and a plain-key `String(localized:)` lookup would not
/// resolve one.
enum LiveRideSheetStrings {
    static let ids: [String] = [
        "liveShareTitle", "liveShareBodyWalk", "liveShareBodyRun", "liveShareBodyRide", "liveShareBodyDrive",
        "liveShareCopy", "liveShareCopied", "liveShareLink", "liveShareLetJoin", "liveShareLetJoinSub",
        "liveShareNotify", "liveShareManageWatchers", "liveShareStop",
        "liveJoinLive", "liveJoinTitleWalk", "liveJoinTitleRun", "liveJoinTitleRide", "liveJoinTitleDrive",
        "liveJoinTitleNoNameWalk", "liveJoinTitleNoNameRun", "liveJoinTitleNoNameRide", "liveJoinTitleNoNameDrive",
        "liveJoinWatch", "liveJoinWalk", "liveJoinRun", "liveJoinRide", "liveJoinDrive",
        "liveJoinNote", "liveJoinWatchOnly", "liveJoinEnded",
        // Product 27 Dec 08:06: a watch-only share never says friends can join.
        "liveShareBodyWatchOnly", "liveShareMessageWatchOnly",
    ]

    static let pluralIds: [String] = [
        "liveShareNotifySub", "liveCountWalk", "liveCountRun", "liveCountRide", "liveCountDrive", "liveCountWatching",
    ]

    enum PluralForm: String { case one, other }

    /// CLDR's integer rules for the app's languages, as Android's `getQuantityString` applies them:
    /// French and Hindi treat 0 as singular; Japanese and Chinese have no singular.
    static func pluralForm(_ count: Int, languageCode: String) -> PluralForm {
        let base = languageCode.split(separator: "-").first.map(String.init) ?? languageCode
        switch base {
        case "fr", "hi": return (count == 0 || count == 1) ? .one : .other
        case "ja", "zh": return .other
        default: return count == 1 ? .one : .other
        }
    }

    /// One string in the app language (or `localeCode`), placeholders unfilled.
    static func text(_ id: String, localeCode: String? = nil) -> String {
        LocalizationHelper.localized(id, localeCode: localeCode)
    }

    /// A plural string with its count filled, in Latin digits as on Android. Negative counts read as 0.
    static func plural(_ id: String, count: Int, localeCode: String? = nil) -> String {
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        let n = max(count, 0)
        let template = text("\(id).\(pluralForm(n, languageCode: code).rawValue)", localeCode: code)
        return String(format: template, locale: Locale(identifier: "en_US_POSIX"), n)
    }

    private static func family(_ activity: LiveRideActivity) -> String {
        switch activity.wordingFamily {
        case .walk: return "Walk"
        case .run: return "Run"
        case .ride: return "Ride"
        case .drive: return "Drive"
        }
    }

    /// "Anyone with the link can watch you… join and ride with you."
    static func shareBody(_ activity: LiveRideActivity, localeCode: String? = nil) -> String {
        text("liveShareBody\(family(activity))", localeCode: localeCode)
    }

    /// The board's body for the link being handed out (Product, 27 Dec 08:06): "Anyone with the
    /// link can watch you on a map." alone for a watch-only link.
    static func shareBody(_ activity: LiveRideActivity, link: String?, localeCode: String? = nil) -> String {
        if let link, LiveRideLink.isWatchOnly(link) { return text("liveShareBodyWatchOnly", localeCode: localeCode) }
        return shareBody(activity, localeCode: localeCode)
    }

    /// The message shared with the link: "Join or watch my live ride on TrackMe: <link>", or
    /// "Watch me live on the map: <link>" for a watch-only link (Product, 27 Dec 08:06).
    static func shareMessage(_ activity: LiveRideActivity, link: String, localeCode: String? = nil) -> String {
        if LiveRideLink.isWatchOnly(link) {
            return String(format: text("liveShareMessageWatchOnly", localeCode: localeCode), link)
        }
        return LiveRideStrings.format("liveRideShareMessage", localeCode: localeCode,
                                      LiveRideStrings.liveNoun(activity, localeCode: localeCode), link) ?? link
    }

    /// "Neha's live ride", or "Live ride" when the session carries no first name.
    static func joinTitle(_ activity: LiveRideActivity, hostFirstName: String?, localeCode: String? = nil) -> String {
        let name = hostFirstName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else { return text("liveJoinTitleNoName\(family(activity))", localeCode: localeCode) }
        return String(format: text("liveJoinTitle\(family(activity))", localeCode: localeCode), name)
    }

    /// "Join and walk", "Join and ride"…
    static func joinAction(_ activity: LiveRideActivity, localeCode: String? = nil) -> String {
        text("liveJoin\(family(activity))", localeCode: localeCode)
    }

    /// The riders icon's screen-reader label: "2 walking", "1 riding"…
    static func ridersLabel(_ activity: LiveRideActivity, count: Int, localeCode: String? = nil) -> String {
        plural("liveCount\(family(activity))", count: count, localeCode: localeCode)
    }

    /// The eye icon's screen-reader label: "3 watching".
    static func watchersLabel(count: Int, localeCode: String? = nil) -> String {
        plural("liveCountWatching", count: count, localeCode: localeCode)
    }

    /// "2 people get the link now and a notice when you stop".
    static func notifySubtitle(trustedWatchers: Int, localeCode: String? = nil) -> String {
        plural("liveShareNotifySub", count: trustedWatchers, localeCode: localeCode)
    }

    /// The board's "18 min" (Product, 26 Dec 09:07): whole minutes under an hour, then "1 hr 5 min",
    /// from the app's own localized "%@ min" and "%@ hr". Latin digits; under a minute reads "0 min".
    static func elapsed(minutes: Int, localeCode: String? = nil) -> String {
        let total = max(minutes, 0)
        let hours = total / 60, rest = total % 60
        func format(_ key: String, _ value: Int) -> String {
            String(format: LocalizationHelper.localized(key, localeCode: localeCode), String(value))
        }
        if hours == 0 { return format("%@ min", rest) }
        if rest == 0 { return format("%@ hr", hours) }
        return format("%@ hr", hours) + " " + format("%@ min", rest)
    }
}
