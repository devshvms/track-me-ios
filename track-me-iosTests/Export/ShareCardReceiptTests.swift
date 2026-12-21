import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import track_me_ios

/// TASK-421 Slice 2e-2: the training receipt on iOS. Twin of Android's `ShareCardReceiptTest`.
final class ShareCardReceiptTests: XCTestCase {

    override class func setUp() {
        super.setUp()
        // The app registers Inter itself; a bare test bundle may not have it, so register it from the repo.
        let font = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("track-me-ios/Resources/Fonts/Inter-Variable.ttf")
        CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil)
    }

    private let loop: [TemplateCoordinate] = (0..<240).map { i in
        let t = (0.06 + Double(i) / 239 * 0.88) * 2 * Double.pi
        return TemplateCoordinate(latitude: 12.97 + 0.0125 * sin(t) + 0.0045 * sin(3 * t),
                                  longitude: 77.59 + 0.017 * cos(t) - 0.004 * cos(2 * t))
    }

    /// `full` full kilometres (the 4th fastest) plus a 0.4 km partial.
    private func splits(_ full: Int) -> ([TemplateAnalytics.SplitBar], [ShareCardSplitRow]) {
        var bars = (0..<full).map { i -> TemplateAnalytics.SplitBar in
            let f = Float((i * 37) % 10) / 10
            return i == 3
                ? TemplateAnalytics.SplitBar(heightFraction: 1, speedFraction: 1, isFastest: true, isPartial: false)
                : TemplateAnalytics.SplitBar(heightFraction: 0.3 + 0.7 * f, speedFraction: f, isFastest: false, isPartial: false)
        }
        bars.append(TemplateAnalytics.SplitBar(heightFraction: 0.5, speedFraction: 0.3, isFastest: false, isPartial: true))
        var rows = (0..<full).map { ShareCardSplitRow(label: "km \($0 + 1)", value: String(format: "6:%02d", (10 + $0 * 3) % 60)) }
        rows.append(ShareCardSplitRow(label: "0.4 km", value: "2:31"))
        return (bars, rows)
    }

    private let run: [ShareCardField: ShareCardFigure] = [
        .distance: ShareCardFigure(label: "Distance", value: "8.4 km"),
        .movingTime: ShareCardFigure(label: "Moving time", value: "49:46"),
        .effort: ShareCardFigure(label: "Pace", value: "6:04 /km"),
        .elevationGain: ShareCardFigure(label: "Elevation gain", value: "84 m"),
    ]
    private let fastestBadge = ShareCardBadge(key: "fastest_1k", headline: "Fastest 1 km · 5:12", subline: "prev 5:20")
    private let longestBadge = ShareCardBadge(key: "longest_distance", headline: "Longest run · 8.4 km", subline: "prev 7.6 km")

    private func content(
        _ size: ShareCardSize = .square,
        route: Bool = true,
        badge: ShareCardBadge?? = .none,
        fullSplits: Int = 8,
        elevation: TemplateAnalytics.ElevationProfile? = nil,
        title: String = "Evening run by the lake",
        figures: [ShareCardField: ShareCardFigure]? = nil
    ) -> ShareCardContent {
        let chosen: ShareCardBadge? = badge ?? fastestBadge
        let (bars, rows) = fullSplits > 0 ? splits(fullSplits) : ([], [])
        let facts = ShareCardFacts(
            title: title,
            figures: figures ?? run,
            route: ShareCardRoute(runs: [loop], joins: [], runIntensities: nil, fastestSegment: nil, endsTrimmed: true),
            placeStart: nil, placeFinish: nil,
            dateLine: "Sun 20 Dec",
            badges: chosen.map { [$0] } ?? [],
            riderCondition: "Rainy",
            elevation: elevation,
            splits: bars,
            splitRows: rows,
            rideLink: nil
        )
        var choices = ShareCardChoices()
        choices.composition = .receipt
        choices.size = size
        choices.showRoute = route
        choices.fields = [.distance, .movingTime, .effort, .elevationGain]
        return ShareCardContent(facts: facts, choices: choices)
    }

    private func render(_ c: ShareCardContent, width: Int? = nil, note: String = "%@ (your note)") -> ReceiptPlan {
        ShareCardRenderer.renderReceipt(c, widthPx: width, conditionNote: note)!
    }

    /// RGBA8 pixels of `image`, row-major from the top, as 0xRRGGBBAA.
    private func pixels(_ image: CGImage) -> [UInt32] {
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data.map { UInt32(bigEndian: $0) }
    }

    private func near(_ rgba: UInt32, _ argb: UInt32, tolerance: Int = 12) -> Bool {
        let r = Int(rgba >> 24 & 0xFF), g = Int(rgba >> 16 & 0xFF), b = Int(rgba >> 8 & 0xFF)
        return abs(r - Int(argb >> 16 & 0xFF)) <= tolerance && abs(g - Int(argb >> 8 & 0xFF)) <= tolerance
            && abs(b - Int(argb & 0xFF)) <= tolerance
    }

    private func count(_ image: CGImage, _ argb: UInt32, in box: CGRect) -> Int {
        let p = pixels(image)
        var n = 0
        for y in Int(box.minY)..<Int(box.maxY) { for x in Int(box.minX)..<Int(box.maxX) where near(p[y * image.width + x], argb) { n += 1 } }
        return n
    }

    // MARK: Layout

    func testEverySectionStacksInOrderInsideTheMarginsAboveTheBrandRow() {
        let long = "A long title that wraps onto a second line for sure, then more"
        for size in ShareCardSize.allCases {
            for route in [true, false] {
                for badge in [fastestBadge, nil] as [ShareCardBadge?] {
                    let s = render(content(size, route: route, badge: .some(badge), title: long)).sections
                    let top: CGFloat = size == .story ? 250 : 64
                    let floor: CGFloat = size == .story ? 1670 : 1016
                    let stack = [ReceiptSection.header, .badge, .hero, .figures, .chart, .splitsTable].compactMap { s[$0] }
                    let tag = "\(size) route=\(route) badge=\(badge != nil)"
                    XCTAssertGreaterThanOrEqual(stack[0].minY, top, tag)
                    for (a, b) in zip(stack, stack.dropFirst()) { XCTAssertLessThanOrEqual(a.maxY, b.minY, "\(tag) overlap") }
                    XCTAssertLessThanOrEqual(stack.last!.maxY, s[.brand]!.minY, "\(tag) clears brand")
                    XCTAssertEqual(s[.brand]!.maxY, floor, "\(tag) brand on floor")
                    XCTAssertNotNil(s[.chart], "\(tag) chart drawn")
                    XCTAssertEqual(s[.badge] != nil, badge != nil, "\(tag) badge")
                    XCTAssertEqual(s[.routeInset] != nil, route, "\(tag) inset")
                }
            }
        }
    }

    func testStoryWithoutABadgeHasRoomForTheSplitsTable() {
        XCTAssertNotNil(render(content(.story, badge: .some(nil))).sections[.splitsTable])
        XCTAssertNil(render(content(.square, badge: .some(nil))).sections[.splitsTable])
    }

    func testTableRowsThinToEvery2nd5thOr10thSplit() {
        XCTAssertEqual(receiptTableRows(count: 8, maxRows: 10), Array(0..<8))
        XCTAssertEqual(receiptTableRows(count: 12, maxRows: 10), [1, 3, 5, 7, 9, 11])
        XCTAssertEqual(receiptTableRows(count: 42, maxRows: 10), [4, 9, 14, 19, 24, 29, 34, 39])
        XCTAssertEqual(receiptTableRows(count: 100, maxRows: 10), [9, 19, 29, 39, 49, 59, 69, 79, 89, 99])
        XCTAssertEqual(receiptTableRows(count: 5, maxRows: 0), [])
    }

    func testPreviewAndExportShareOneLayout() {
        let c = content(.story)
        let export = render(c)
        let preview = render(c, width: 540)
        XCTAssertEqual(export.sections, preview.sections)
        XCTAssertEqual(preview.image.height, 960)
    }

    // MARK: Pixels

    func testStoryLeavesTheTopAndBottom250PxUntouched() {
        for route in [true, false] {
            let image = render(content(.story, route: route)).image
            let p = pixels(image)
            for y in Array(0..<250) + Array(1670..<1920) {
                for x in 0..<1080 where !near(p[y * 1080 + x], ShareCardColors.navy900, tolerance: 2) {
                    return XCTFail("route=\(route) (\(x),\(y))")
                }
            }
        }
    }

    func testRouteOffDrawsNoInset() {
        let plan = render(content(route: false))
        XCTAssertNil(plan.sections[.routeInset])
        // Where the inset would be, above the header's divider: no navy/700 panel and no route.
        let inset = CGRect(x: 816, y: 64, width: 200, height: plan.sections[.header]!.maxY - 64)
        XCTAssertEqual(count(plan.image, ShareCardColors.navy700, in: inset), 0)
        XCTAssertEqual(count(plan.image, ShareCardColors.cyan, in: inset), 0)
    }

    func testTheFastestBarIsGoldOnlyWhenTheBadgeIsTheFastest1Km() {
        let gold = render(content(badge: .some(fastestBadge)))
        XCTAssertGreaterThan(count(gold.image, ShareCardColors.gold, in: gold.sections[.chart]!), 500)
        let other = render(content(badge: .some(longestBadge)))
        XCTAssertEqual(count(other.image, ShareCardColors.gold, in: other.sections[.chart]!), 0)
        let none = render(content(badge: .some(nil)))
        XCTAssertEqual(count(none.image, ShareCardColors.gold, in: CGRect(x: 0, y: 0, width: 1080, height: 1080)), 0)
    }

    func testElevationIsTheChartWhenThereAreNoUsableSplits() {
        let profile = TemplateAnalytics.ElevationProfile(heights: (0..<72).map { 0.1 + 0.8 * Float($0 % 24) / 24 }, gainMeters: 84)
        let plan = render(content(fullSplits: 0, elevation: profile))
        let chart = plan.sections[.chart]!
        XCTAssertEqual(count(plan.image, ShareCardColors.cyan, in: chart), 0) // 40 % cyan, not solid
        XCTAssertGreaterThan(count(plan.image, 0xFF1B5673, in: chart), 2000) // cyan at 40 % over navy/900
        XCTAssertNil(render(content(fullSplits: 0, elevation: nil)).sections[.chart])
    }

    func testOutOfRangeBarHeightsStayInsideTheChart() {
        let facts = ShareCardFacts(
            title: "x", figures: run, route: nil, placeStart: nil, placeFinish: nil, dateLine: "d", badges: [],
            riderCondition: nil, elevation: nil,
            splits: [TemplateAnalytics.SplitBar(heightFraction: 1.6, speedFraction: 1, isFastest: false, isPartial: false),
                     TemplateAnalytics.SplitBar(heightFraction: -0.4, speedFraction: 0, isFastest: false, isPartial: false)],
            rideLink: nil)
        var choices = ShareCardChoices()
        choices.composition = .receipt
        let plan = render(ShareCardContent(facts: facts, choices: choices))
        let chart = plan.sections[.chart]!
        // Nothing cyan between the figures' rule and the chart's top.
        let above = CGRect(x: chart.minX, y: chart.minY - 14, width: chart.width, height: 14)
        XCTAssertEqual(count(plan.image, ShareCardColors.cyan, in: above), 0)
    }

    /// A contact sheet for review, written to the temporary directory; never asserted on.
    func testWritesAReceiptContactSheet() throws {
        let bike: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(label: "Distance", value: "42.7 km"),
            .movingTime: ShareCardFigure(label: "Moving time", value: "1:45:12"),
            .effort: ShareCardFigure(label: "Speed", value: "24.3 km/h"),
            .elevationGain: ShareCardFigure(label: "Elevation gain", value: "312 m"),
        ]
        let de: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(label: "Distanz", value: "8,4 km"),
            .movingTime: ShareCardFigure(label: "Bewegungszeit", value: "49:46"),
            .effort: ShareCardFigure(label: "Durchschnittstempo", value: "6:04 /km"),
            .elevationGain: ShareCardFigure(label: "Höhenmeter", value: "84 m"),
        ]
        var cells: [CGImage] = []
        for figures in [run, bike] {
            for size in ShareCardSize.allCases {
                for route in [true, false] {
                    for badge in [fastestBadge, nil] as [ShareCardBadge?] {
                        let c = content(size, route: route, badge: .some(badge), fullSplits: figures == bike ? 42 : 8, figures: figures)
                        cells.append(render(c, width: 360).image)
                    }
                }
            }
        }
        for size in ShareCardSize.allCases {
            for route in [true, false] {
                let c = content(size, route: route, badge: .some(longestBadge),
                                title: "Abendlauf am See mit einem sehr langen Titel, der umbricht", figures: de)
                cells.append(render(c, width: 360, note: "%@ (deine Notiz)").image)
            }
        }
        let columns = 8, cellH = 640
        let rows = (cells.count + columns - 1) / columns
        let sheet = CGContext(data: nil, width: columns * 370, height: rows * (cellH + 10), bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        sheet.setFillColor(CGColor(srgbRed: 60 / 255, green: 64 / 255, blue: 72 / 255, alpha: 1))
        sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
        for (i, cell) in cells.enumerated() {
            let x = (i % columns) * 370 + 5
            let top = (i / columns) * (cellH + 10) + 5
            sheet.draw(cell, in: CGRect(x: x, y: sheet.height - top - cell.height, width: cell.width, height: cell.height))
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("task-421-receipt-sheet-ios.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, sheet.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        print("contact sheet: \(url.path)")
    }
}
