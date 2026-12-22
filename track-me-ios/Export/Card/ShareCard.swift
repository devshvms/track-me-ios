import Foundation

/// TASK-421: the share studio's three compositions. The raw value is the telemetry value and is
/// identical on Android.
nonisolated enum ShareCardComposition: String, CaseIterable, Sendable {
    case postcard
    case receipt
    case photoStickers = "photo_stickers"
}

nonisolated enum ShareCardSize: String, CaseIterable, Sendable {
    case square, story

    var canvas: TemplateCanvas {
        switch self {
        case .square: return .square
        case .story: return .story
        }
    }
}

/// Every figure a card can carry. `effort` is pace for Run and Walk and speed for everything else.
nonisolated enum ShareCardField: CaseIterable, Sendable {
    case distance, movingTime, effort, elapsedTime, elevationGain, fastestSplit
}

/// What the rider picked. One value for all three compositions and both sizes, so changing the focus
/// or the size never loses a choice. The defaults are the signed-off ones (SCOPE_1.9.6 §4).
nonisolated struct ShareCardChoices: Equatable {
    var composition: ShareCardComposition = .postcard
    var size: ShareCardSize = .square
    var showRoute = true
    var place: PlaceReference = .off
    var showDate = true
    var showBadge = true
    /// The rider's own words about the conditions. Separate from every other choice.
    var showCondition = true
    /// Which award, when an activity earned several. Nil means the leading one. A chosen award that
    /// the activity no longer holds shows no badge, never a different one the rider did not pick.
    var badgeKey: String?
    /// In the rider's order.
    var fields: [ShareCardField] = [.distance, .movingTime, .effort]

    /// The fields that will draw: chosen, supported by this activity, in order, within the limit.
    func shownFields(supported: Set<ShareCardField>) -> [ShareCardField] {
        Array(fields.filter(supported.contains).prefix(composition.figureLimit))
    }

    /// Whether [field] can be switched on: a full card takes no more until one is switched off (§11).
    func canAdd(_ field: ShareCardField, supported: Set<ShareCardField>) -> Bool {
        fields.contains(field) || shownFields(supported: supported).count < composition.figureLimit
    }

    /// Switches a field on or off. Switching on past the limit does nothing.
    mutating func setField(_ field: ShareCardField, on: Bool, supported: Set<ShareCardField>) {
        if on {
            guard !fields.contains(field), canAdd(field, supported: supported) else { return }
            fields.append(field)
        } else {
            fields.removeAll { $0 == field }
        }
    }

    /// After a composition change, keeps the first fields that fit, so every toggle that reads on draws.
    mutating func fitFields(supported: Set<ShareCardField>) {
        let shown = shownFields(supported: supported)
        fields = fields.filter { !supported.contains($0) || shown.contains($0) }
    }
}

extension ShareCardComposition {
    /// SCOPE_1.9.6 §11: up to 3 figures on the postcard and stickers, 4 on the receipt.
    var figureLimit: Int { self == .receipt ? 4 : 3 }
}

nonisolated struct ShareCardFigure: Equatable {
    var label: String
    var value: String
}

nonisolated struct ShareCardBadge: Equatable {
    var key: String
    var headline: String
    var subline: String?
}

/// Everything that could reveal where an activity went, kept in one place so it is removed as one.
nonisolated struct ShareCardRoute: Equatable {
    var runs: [[TemplateCoordinate]]
    var joins: [[TemplateCoordinate]]
    var runIntensities: [[Float]]?
    var fastestSegment: [TemplateCoordinate]?
    /// Whether both ends were really cut back. When trim is on, `RoutePrivacyTrim.trim` returns
    /// empty points for a route of 400 m or less (and sets `hiddenTooShortToTrim`).
    var endsTrimmed: Bool
}

/// One split as finished text, in the same order as `splits`: "km 3" · "6:02". A partial last split is
/// labelled with its real distance ("0.4 km"). The receipt's story table and its partial bar read these.
nonisolated struct ShareCardSplitRow: Equatable {
    let label: String
    let value: String
}

/// What is known about the activity: finished, localised text and geometry, before any choice.
nonisolated struct ShareCardFacts {
    var title: String
    /// Only figures this activity supports.
    var figures: [ShareCardField: ShareCardFigure]
    var route: ShareCardRoute?
    var placeStart: String?
    var placeFinish: String?
    var dateLine: String
    /// Only awards the stored activity still supports, leading one first.
    var badges: [ShareCardBadge]
    /// What the rider wrote about the conditions, such as "Rainy". Never inferred, nil when they didn't.
    var riderCondition: String?
    var elevation: TemplateAnalytics.ElevationProfile?
    var splits: [TemplateAnalytics.SplitBar]
    /// Text for `splits`, same order. Empty when not supplied: the receipt then draws bars only.
    var splitRows: [ShareCardSplitRow] = []
    /// `ReplayDeepLink.forRide(ride)`. Identifies the activity, so it travels only with the route.
    var rideLink: String?
}

/// Exactly what a card may show, and the only thing a renderer is given. The twin of Android's
/// `ShareCardContent`.
///
/// Preview, save and share all draw from one of these, and its equality is the render cache key: a
/// picture made while the route was on can never be reused once it is off. A basemap may only be
/// requested for `route`; with no route there are no coordinates to request one for.
nonisolated struct ShareCardContent: Equatable {
    let composition: ShareCardComposition
    let size: ShareCardSize
    let title: String
    let figures: [ShareCardFigure]
    let route: ShareCardRoute?
    let placeLine: String?
    let dateLine: String?
    let badge: ShareCardBadge?
    /// To be labelled as the rider's observation, not as a measurement.
    let conditionLine: String?
    let elevation: TemplateAnalytics.ElevationProfile?
    let splits: [TemplateAnalytics.SplitBar]
    let splitRows: [ShareCardSplitRow]
    let link: String

    /// Applies the rider's choices to the facts. The one place disclosure is decided.
    init(facts: ShareCardFacts, choices: ShareCardChoices) {
        let route = facts.route.flatMap { route in
            choices.showRoute && route.endsTrimmed && route.runs.contains { $0.count > 1 } ? route : nil
        }
        var seen = Set<ShareCardField>()
        composition = choices.composition
        size = choices.size
        title = facts.title
        figures = choices.fields.filter { seen.insert($0).inserted }.compactMap { facts.figures[$0] }
        self.route = route
        placeLine = PlaceLabelPolicy.line(choices.place, start: facts.placeStart, finish: facts.placeFinish)
        dateLine = choices.showDate ? facts.dateLine : nil
        badge = choices.showBadge
            ? facts.badges.first { choices.badgeKey == nil || $0.key == choices.badgeKey }
            : nil
        let condition = facts.riderCondition?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        conditionLine = choices.showCondition && !condition.isEmpty ? condition : nil
        elevation = facts.elevation
        splits = facts.splits
        splitRows = facts.splitRows
        link = ShareCardLink.make(rideLink: route == nil ? nil : facts.rideLink)
    }

    /// For `export_saved_to_gallery` and `export_shared`. Reports what the card shows rather than what
    /// was switched on, and never a value: no place, title, date or figure.
    var telemetryProperties: [String: Any] {
        [
            "composition": composition.rawValue,
            "size": size.rawValue,
            "route": route != nil,
            "place": placeLine != nil,
            "badge": badge != nil,
        ]
    }
}

/// The link printed on a card, attributed to it. Without a ride link it is the install page, which
/// says nothing about the activity.
nonisolated enum ShareCardLink {
    static func make(rideLink: String?) -> String {
        let ride = rideLink.flatMap { ReplayDeepLink.isTrackMeLink($0) ? $0 : nil }
        return (ride ?? ReplayDeepLink.prefix) + "?utm_source=share_card"
    }
}
