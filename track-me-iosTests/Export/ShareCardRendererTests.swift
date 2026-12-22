import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import track_me_ios

/// TASK-421 Slice 2e-1: the route postcard on iOS. Twin of Android's `ShareCardRendererTest`.
final class ShareCardRendererTests: XCTestCase {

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

    private func content(
        size: ShareCardSize = .square,
        route: Bool = true,
        badge: Bool = true,
        fields: [ShareCardField] = [.distance, .movingTime, .effort],
        title: String = "Evening run by the lake",
        figures: [ShareCardField: ShareCardFigure]? = nil
    ) -> ShareCardContent {
        let facts = ShareCardFacts(
            title: title,
            figures: figures ?? [
                .distance: ShareCardFigure(label: "Distance", value: "8.4 km"),
                .movingTime: ShareCardFigure(label: "Moving time", value: "49:46"),
                .effort: ShareCardFigure(label: "Pace", value: "6:04 /km"),
            ],
            route: ShareCardRoute(runs: [loop], joins: [], runIntensities: nil, fastestSegment: nil, endsTrimmed: true),
            placeStart: nil, placeFinish: nil,
            dateLine: "Sun 20 Dec",
            badges: [ShareCardBadge(key: "longest_distance", headline: "Longest run · 8.4 km", subline: "prev 7.6 km")],
            riderCondition: "Rainy",
            elevation: nil,
            splits: [],
            rideLink: nil
        )
        var choices = ShareCardChoices()
        choices.size = size
        choices.showRoute = route
        choices.showBadge = badge
        choices.fields = fields
        return ShareCardContent(facts: facts, choices: choices)
    }

    private func render(_ c: ShareCardContent, width: Int? = nil) -> CGImage {
        ShareCardRenderer.renderPostcard(c, widthPx: width, conditionNote: "%@ (your note)")!
    }

    /// RGBA8 pixels of `image`, row-major from the top.
    private func pixels(_ image: CGImage) -> [UInt32] {
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        // byteOrder32Big + premultipliedLast: 0xRRGGBBAA.
        return data.map { UInt32(bigEndian: $0) }
    }

    private func near(_ rgba: UInt32, _ argb: UInt32, tolerance: Int = 12) -> Bool {
        let r = Int(rgba >> 24 & 0xFF), g = Int(rgba >> 16 & 0xFF), b = Int(rgba >> 8 & 0xFF)
        return abs(r - Int(argb >> 16 & 0xFF)) <= tolerance && abs(g - Int(argb >> 8 & 0xFF)) <= tolerance
            && abs(b - Int(argb & 0xFF)) <= tolerance
    }

    private func count(_ image: CGImage, _ argb: UInt32, rows: Range<Int>? = nil) -> Int {
        let p = pixels(image)
        let range = rows ?? 0..<image.height
        var n = 0
        for y in range { for x in 0..<image.width where near(p[y * image.width + x], argb) { n += 1 } }
        return n
    }

    // MARK: Layout (same numbers as Android)

    func testRouteOnPutsFiguresInFooterAndRouteBoxAvoidsTheBadge() {
        let on = PostcardLayout(content())
        XCTAssertNil(on.hero)
        XCTAssertEqual(on.footerFigures.count, 3)
        XCTAssertEqual(on.routeBox, CGRect(x: 64, y: 140, width: 952, height: 516))
        XCTAssertEqual(PostcardLayout(content(badge: false)).routeBox?.minY, 64)
        let story = PostcardLayout(content(size: .story))
        XCTAssertEqual(story.routeBox?.minY, 250)
        XCTAssertEqual(story.routeBox?.maxY, 1176)
    }

    func testRouteOffMakesTheFirstFigureTheHero() {
        let off = PostcardLayout(content(route: false))
        XCTAssertEqual(off.hero?.label, "Distance")
        XCTAssertEqual(off.footerFigures.map(\.label), ["Moving time", "Pace"])
        XCTAssertNil(off.routeBox)
    }

    func testAtMostThreeFigures() {
        let four: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(label: "Distance", value: "8.4 km"),
            .movingTime: ShareCardFigure(label: "Moving time", value: "49:46"),
            .effort: ShareCardFigure(label: "Pace", value: "6:04 /km"),
            .elevationGain: ShareCardFigure(label: "Elevation gain", value: "84 m"),
        ]
        let c = content(fields: [.distance, .movingTime, .effort, .elevationGain], figures: four)
        XCTAssertEqual(PostcardLayout(c).footerFigures.count, 3)
    }

    // MARK: Pixels

    func testStorySafeZonesCarryNoTextBadgeOrBrand() {
        let image = render(content(size: .story))
        let p = pixels(image)
        // Top: the map area's plain navy/700 under a route that starts at y 250. Bottom: plain navy/900.
        for y in 0..<250 { for x in 0..<1080 where !near(p[y * 1080 + x], ShareCardColors.navy700, tolerance: 2) {
            return XCTFail("top safe zone touched at (\(x),\(y))")
        } }
        for y in 1670..<1920 { for x in 0..<1080 where !near(p[y * 1080 + x], ShareCardColors.navy900, tolerance: 2) {
            return XCTFail("bottom safe zone touched at (\(x),\(y))")
        } }
    }

    func testRouteOffLeavesNoRouteAnywhere() {
        XCTAssertEqual(count(render(content(route: false)), ShareCardColors.cyan), 0)
        XCTAssertGreaterThan(count(render(content(route: true)), ShareCardColors.cyan), 2000)
    }

    func testGoldOnlyWithABadge() {
        XCTAssertGreaterThan(count(render(content(badge: true)), ShareCardColors.gold), 300)
        XCTAssertEqual(count(render(content(badge: false)), ShareCardColors.gold), 0)
    }

    func testPreviewIsTheExportAtAnotherWidth() {
        let preview = render(content(size: .story), width: 540)
        XCTAssertEqual(preview.width, 540)
        XCTAssertEqual(preview.height, 960)
        let export = render(content(size: .story))
        XCTAssertEqual(export.height, 1920)
        // Same layout: the share of cyan pixels matches within a few percent.
        let a = Double(count(preview, ShareCardColors.cyan)) / Double(540 * 960)
        let b = Double(count(export, ShareCardColors.cyan)) / Double(1080 * 1920)
        XCTAssertEqual(a, b, accuracy: b * 0.15)
    }

    // MARK: Text

    /// Inter's optical size is pinned to the design size, so text measures the same at every scale and a
    /// preview never truncates what the export shows in full.
    func testTextMeasuresTheSameAtEveryScale() {
        let badge = ShareCardBadge(key: "longest_distance", headline: "Longest run · 8.4 km", subline: "prev 7.6 km")
        let widths = [1.0, 0.5, 1.0 / 3.0].map { (u: CGFloat) -> CGFloat in
            let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return CardDrawScope(context: context, u: u)
                .drawBadge(badge, origin: .zero, sizes: PostcardLayout.sizes(story: true), maxWidth: 952, draw: false)
        }
        for w in widths.dropFirst() { XCTAssertEqual(w, widths[0], accuracy: 1) }
    }

    func testSplitFigureValue() {
        XCTAssertTrue(splitFigureValue("6:04 /km") == ("6:04", "/km"))
        XCTAssertTrue(splitFigureValue("49:46") == ("49:46", nil))
        XCTAssertTrue(splitFigureValue("km ") == ("km ", nil))
    }

    func testMetaLineMarksTheConditionAsTheRidersNote() {
        let line = postcardMetaLine(content()) { "\($0) (your note)" }
        XCTAssertEqual(line, "Sun 20 Dec · Rainy (your note)")
    }

    /// A contact sheet for review, written to the temporary directory; never asserted on.
    func testWritesAPostcardContactSheet() throws {
        var cells: [CGImage] = []
        let long = "Abendlauf am See mit einem sehr langen Titel, der umbricht"
        for size in ShareCardSize.allCases {
            for route in [true, false] {
                for badge in [true, false] {
                    cells.append(ShareCardRenderer.renderPostcard(content(size: size, route: route, badge: badge), widthPx: 360, conditionNote: "%@ (your note)")!)
                }
            }
        }
        let de: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(label: "Distanz", value: "8,4 km"),
            .movingTime: ShareCardFigure(label: "Bewegungszeit", value: "49:46"),
            .effort: ShareCardFigure(label: "Durchschnittstempo", value: "6:04 /km"),
        ]
        for size in ShareCardSize.allCases {
            cells.append(ShareCardRenderer.renderPostcard(content(size: size, title: long, figures: de), widthPx: 360, conditionNote: "%@ (deine Notiz)")!)
        }
        let columns = 5, cellH = 640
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
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("task-421-postcard-sheet-ios.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, sheet.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        print("contact sheet: \(url.path)")
    }
}
