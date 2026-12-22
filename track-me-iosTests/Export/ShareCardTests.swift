import XCTest
@testable import track_me_ios

/// TASK-421: what a shared card may disclose. Twin of Android's `ShareCardTest`.
final class ShareCardTests: XCTestCase {

    private let line = [
        TemplateCoordinate(latitude: 12.345678, longitude: 77.654321),
        TemplateCoordinate(latitude: 12.345999, longitude: 77.654999),
    ]

    private func route(trimmed: Bool = true) -> ShareCardRoute {
        ShareCardRoute(runs: [line], joins: [line], runIntensities: [[0.1, 0.9]], fastestSegment: line, endsTrimmed: trimmed)
    }

    private func facts() -> ShareCardFacts {
        ShareCardFacts(
            title: "Morning Run",
            figures: [
                .distance: ShareCardFigure(label: "DISTANCE", value: "10.0 km"),
                .movingTime: ShareCardFigure(label: "MOVING TIME", value: "1:00:45"),
                .effort: ShareCardFigure(label: "AVG PACE", value: "6:04 /km"),
                .elevationGain: ShareCardFigure(label: "ELEVATION", value: "84 m"),
            ],
            route: route(),
            placeStart: "Nagavara", placeFinish: "Nagavara",
            dateLine: "SUN 20 DEC",
            badges: [
                ShareCardBadge(key: "first_10k", headline: "First 10 km"),
                ShareCardBadge(key: "longest_distance", headline: "Longest run", subline: "Previous best 8.2 km"),
            ],
            riderCondition: "Rainy",
            elevation: TemplateAnalytics.ElevationProfile(heights: [0.1, 0.5], gainMeters: 84),
            splits: [TemplateAnalytics.SplitBar(heightFraction: 1, speedFraction: 1, isFastest: true, isPartial: false)],
            rideLink: "https://trackme.shvms.in/r/abc123def456"
        )
    }

    private func card(_ choices: ShareCardChoices = ShareCardChoices(), _ change: (inout ShareCardFacts) -> Void = { _ in }) -> ShareCardContent {
        var facts = facts()
        change(&facts)
        return ShareCardContent(facts: facts, choices: choices)
    }

    func testDefaultsShowRouteDateLeadingBadgeAndWrittenConditionButNeverThePlace() {
        let card = card()
        XCTAssertEqual(card.route, route())
        XCTAssertNil(card.placeLine)
        XCTAssertEqual(card.dateLine, "SUN 20 DEC")
        XCTAssertEqual(card.badge?.key, "first_10k")
        XCTAssertEqual(card.conditionLine, "Rainy")
        XCTAssertEqual(card.figures.map(\.value), ["10.0 km", "1:00:45", "6:04 /km"])
        XCTAssertEqual(card.link, "https://trackme.shvms.in/r/abc123def456?utm_source=share_card")
    }

    func testRouteOffLeavesNothingOfTheRouteInAnyCompositionOrSize() {
        for composition in ShareCardComposition.allCases {
            for size in ShareCardSize.allCases {
                let card = card(ShareCardChoices(composition: composition, size: size, showRoute: false))
                XCTAssertNil(card.route)
                XCTAssertEqual(card.link, "https://trackme.shvms.in/r/?utm_source=share_card")
                let everything = String(reflecting: card)
                for trace in ["12.345", "77.654", "abc123def456", "Nagavara"] {
                    XCTAssertFalse(everything.contains(trace), "\(composition) \(size) leaks \(trace)")
                }
                // A chart-only card still tells the story of the run.
                XCTAssertNotNil(card.elevation)
                XCTAssertFalse(card.splits.isEmpty)
            }
        }
    }

    func testTurningTheRouteOffChangesTheCacheKey() {
        XCTAssertNotEqual(card(), card(ShareCardChoices(showRoute: false)))
        XCTAssertEqual(card(), card())
    }

    func testRouteWhoseEndsCouldNotBeTrimmedIsNotShownAndNeitherIsItsLink() {
        let short = card { $0.route?.endsTrimmed = false }
        XCTAssertNil(short.route)
        XCTAssertFalse(short.link.contains("abc123def456"))
        XCTAssertEqual(short.telemetryProperties["route"] as? Bool, false)
        XCTAssertNil(card { $0.route?.runs = [[self.line[0]]] }.route)
        XCTAssertNil(card { $0.route = nil }.route)
    }

    func testPlaceIsASeparateChoiceAndAnUnresolvedOnePrintsNothing() {
        let placed = card(ShareCardChoices(showRoute: false, place: .startAndFinish))
        XCTAssertEqual(placed.placeLine, "Nagavara")
        XCTAssertNil(placed.route)
        let unresolved = card(ShareCardChoices(place: .startAndFinish)) { $0.placeStart = nil; $0.placeFinish = nil }
        XCTAssertNil(unresolved.placeLine)
        XCTAssertEqual(unresolved.telemetryProperties["place"] as? Bool, false)
    }

    func testFieldsKeepTheRidersOrderAndDropWhatTheActivityCannotSupport() {
        let choices = ShareCardChoices(fields: [.elevationGain, .fastestSplit, .distance, .elevationGain])
        XCTAssertEqual(card(choices).figures.map(\.value), ["84 m", "10.0 km"])
    }

    func testOneBadgeAtMostAndAChosenOneThatIsGoneIsNeverReplacedByAnother() {
        XCTAssertEqual(card(ShareCardChoices(badgeKey: "longest_distance")).badge?.key, "longest_distance")
        // The rider chose "longest run", then trimmed the ride so that it no longer is.
        let trimmed = card(ShareCardChoices(badgeKey: "longest_distance")) { $0.badges.removeLast() }
        XCTAssertNil(trimmed.badge)
        XCTAssertEqual(trimmed.telemetryProperties["badge"] as? Bool, false)
        XCTAssertNil(card(ShareCardChoices(showBadge: false)).badge)
        XCTAssertNil(card { $0.badges = [] }.badge)
    }

    func testTheRidersConditionHasItsOwnChoiceAndShowsOnlyWhenTheyWroteOne() {
        for composition in ShareCardComposition.allCases {
            for size in ShareCardSize.allCases {
                var choices = ShareCardChoices(composition: composition, size: size)
                XCTAssertEqual(card(choices).conditionLine, "Rainy")
                choices.showCondition = false
                XCTAssertNil(card(choices).conditionLine)
            }
        }
        // Independent both ways: hiding it hides nothing else, and hiding everything else keeps it.
        XCTAssertEqual(card(ShareCardChoices(showCondition: false)), card { $0.riderCondition = nil })
        let onlyCondition = card(ShareCardChoices(showRoute: false, showDate: false, showBadge: false))
        XCTAssertEqual(onlyCondition.conditionLine, "Rainy")
        for unwritten in [nil, "", "  \n"] {
            XCTAssertNil(card { $0.riderCondition = unwritten }.conditionLine)
        }
        XCTAssertEqual(card { $0.riderCondition = " Rainy\n" }.conditionLine, "Rainy")
        XCTAssertFalse(card().telemetryProperties.values.contains { $0 as? String == "Rainy" })
    }

    func testTelemetryNamesWhatTheCardShowsAndCarriesNoValues() {
        let properties = card(ShareCardChoices(composition: .photoStickers, size: .story)).telemetryProperties
        XCTAssertEqual(properties as NSDictionary, [
            "composition": "photo_stickers", "size": "story", "route": true, "place": false, "badge": true,
        ] as NSDictionary)
    }

    func testOnlyATrackMeRideLinkCanBePrinted() {
        XCTAssertEqual(ShareCardLink.make(rideLink: "https://example.com/r/abc"), "https://trackme.shvms.in/r/?utm_source=share_card")
        // The existing renderer refuses links that fail this check.
        XCTAssertTrue(ReplayDeepLink.isTrackMeLink(ShareCardLink.make(rideLink: nil)))
        XCTAssertTrue(ReplayDeepLink.isTrackMeLink(ShareCardLink.make(rideLink: facts().rideLink)))
    }
}
