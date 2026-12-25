import Foundation

/// TASK-465 / TASK-460: the recap's text. Product (25 Dec 06:00): iOS mirrors Android's `recap*`
/// keys and texts from And #87, all seven languages, and both apps take TASK-460's later pass.
///
/// Ids are Android's; values come from Localizable.xcstrings in the app language, keyed by the
/// English text as the rest of the app is. "Pause" already means pausing a ride there, with other
/// translations, so the recap's play/pause label is "Recap: Pause". Android's `%1$s` is `%1$@`.
enum RecapStrings {
    static let keys: [String: String] = [
        "recapVideoTitle": "Recap video",
        "recapVideoCardSubtitle": "Preview and share your trips as a short video",
        "recapPeriodWeek": "Week",
        "recapPeriodMonth": "Month",
        "recapPeriodYear": "My %1$d",
        "recapHookLineOneWeek": "I thought I barely moved this week",
        "recapHookLineOneMonth": "I thought I barely moved this month",
        "recapHookLineOneYear": "I thought I barely travelled in %1$d",
        "recapHookLineTwo": "so TrackMe mapped every km",
        "recapOutroStats": "%1$d trips · %2$d cities · %3$d countries",
        "recapOutroTripsCount": "%1$d trips",
        "recapOutroCitiesCount": "%1$d cities",
        "recapOutroCountriesCount": "%1$d countries",
        "recapOutroMoreTrips": "+%1$d more trips",
        "recapMappedWith": "Mapped with TrackMe · trackme.shvms.in",
        "recapEmptyGentle": "Record at least 2 trips and 5 km in this period to create a recap video.",
        "recapShowPlaceNames": "Place names",
        "recapShowCountryLabel": "Country label",
        "recapTripsIncluded": "Trips included",
        "recapSaveVideo": "Save video",
        "recapShareVideo": "Share video",
        "recapExportingProgress": "Creating video · %1$d%%",
        "recapSavedToMovies": "Saved to Movies/TrackMe",
        "recapSavedToPhotos": "Saved to Photos",
        "recapExportFailed": "Could not create the recap video.",
        "recapSummaryAccessibility": "%1$@ recap: %2$@ across %3$d trips",
        "recapRemindersTitle": "Recap reminders",
        "recapRemindersDescription": "Notify on Monday mornings, the 1st of each month, and year-end when a recap is ready",
        // One title per period (Product, 25 Dec 21:17, STRINGS_1.9.8_POSTCARDS.md): Month takes the
        // month's stand-alone name, Year the year's digits. Their English matches, so Year is prefixed.
        "recapNotifTitleWeek": "Your weekly recap is ready",
        "recapNotifTitleMonth": "Your %1$@ recap is ready",
        "recapNotifTitleYear": "Recap: Your %1$@ recap is ready",
        "recapNotifBody": "%1$d trips mapped · %2$@. Tap to preview and share.",
        "recapPlayLabel": "Play",
        "recapPauseLabel": "Recap: Pause",
    ]

    /// One string in the app language (or `localeCode`), placeholders unfilled.
    static func text(_ id: String, localeCode: String? = nil) -> String? {
        keys[id].map { LocalizationHelper.localized($0, localeCode: localeCode) }
    }

    /// A string with its placeholders filled. Numbers aren't grouped, as on Android: a year reads
    /// "My 2026", never "My 2,026". All seven languages use Latin digits.
    static func format(_ id: String, localeCode: String? = nil, _ arguments: CVarArg...) -> String? {
        text(id, localeCode: localeCode).map { String(format: $0, arguments: arguments) }
    }
}
