import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import track_me_ios

/// TASK-421 Slice 2e-3: photo stickers on iOS. Twin of Android's `ShareCardStickersTest`.
/// Every photo here is synthetic: no real photo or ride data.
final class ShareCardStickersTests: XCTestCase {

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
    private let longest = ShareCardBadge(key: "longest_distance", headline: "Longest run · 8.4 km", subline: "prev 7.6 km")

    private func content(
        _ size: ShareCardSize = .square,
        route: Bool = true,
        badge: ShareCardBadge?? = .none,
        place: String? = "Ulsoor Lake",
        figures: [ShareCardField: ShareCardFigure]? = nil
    ) -> ShareCardContent {
        let chosen: ShareCardBadge? = badge ?? longest
        let facts = ShareCardFacts(
            title: "Evening run by the lake",
            figures: figures ?? [
                .distance: ShareCardFigure(label: "Distance", value: "8.4 km"),
                .movingTime: ShareCardFigure(label: "Moving time", value: "49:46"),
                .effort: ShareCardFigure(label: "Pace", value: "6:04 /km"),
            ],
            route: ShareCardRoute(runs: [loop], joins: [], runIntensities: nil, fastestSegment: nil, endsTrimmed: true),
            placeStart: nil, placeFinish: place,
            dateLine: "Sun 20 Dec",
            badges: chosen.map { [$0] } ?? [],
            riderCondition: nil, elevation: nil, splits: [], rideLink: nil
        )
        var choices = ShareCardChoices()
        choices.composition = .photoStickers
        choices.size = size
        choices.showRoute = route
        choices.place = place == nil ? .off : .finishOnly
        return ShareCardContent(facts: facts, choices: choices)
    }

    // MARK: Synthetic photos

    private func photo(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        draw(c)
        return c.makeImage()!
    }

    private func solid(_ argb: UInt32, _ w: Int = 400, _ h: Int = 300) -> CGImage {
        photo(w, h) { $0.setFillColor(ShareCardColors.cg(argb)); $0.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
    }

    /// Bright sky over dark ground (CG's origin is bottom-left, so the sky is the upper half).
    private func scene(_ w: Int, _ h: Int, sky: UInt32, ground: UInt32) -> CGImage {
        photo(w, h) { c in
            c.setFillColor(ShareCardColors.cg(ground)); c.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
            c.setFillColor(ShareCardColors.cg(sky)); c.fill(CGRect(x: 0, y: h / 2, width: w, height: h - h / 2))
        }
    }

    private func render(_ c: ShareCardContent, photo: CGImage? = nil, arrangement: StickerArrangement = StickerArrangement(),
                        width: Int? = nil) -> StickerPlan {
        ShareCardRenderer.renderStickers(c, photo: photo ?? solid(0xFF404040), arrangement: arrangement, widthPx: width)!
    }

    private func pixels(_ image: CGImage) -> [UInt32] {
        var data = [UInt32](repeating: 0, count: image.width * image.height)
        data.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return data.map { UInt32(bigEndian: $0) } // 0xRRGGBBAA
    }

    private func near(_ rgba: UInt32, _ argb: UInt32, tolerance: Int = 12) -> Bool {
        let r = Int(rgba >> 24 & 0xFF), g = Int(rgba >> 16 & 0xFF), b = Int(rgba >> 8 & 0xFF)
        return abs(r - Int(argb >> 16 & 0xFF)) <= tolerance && abs(g - Int(argb >> 8 & 0xFF)) <= tolerance
            && abs(b - Int(argb & 0xFF)) <= tolerance
    }

    private func count(_ image: CGImage, _ argb: UInt32, in box: CGRect) -> Int {
        let p = pixels(image)
        var n = 0
        for y in max(0, Int(box.minY))..<min(image.height, Int(box.maxY)) {
            for x in max(0, Int(box.minX))..<min(image.width, Int(box.maxX)) where near(p[y * image.width + x], argb) { n += 1 }
        }
        return n
    }

    private func inside(_ inner: CGRect, _ outer: CGRect) -> Bool {
        inner.minX >= outer.minX - 0.5 && inner.minY >= outer.minY - 0.5 && inner.maxX <= outer.maxX + 0.5 && inner.maxY <= outer.maxY + 0.5
    }

    // MARK: Layout

    func testDefaultsFollow11_3AndStayInsideTheMarginsAndSafeZones() {
        for size in ShareCardSize.allCases {
            let story = size == .story
            let h: CGFloat = story ? 1920 : 1080
            let plan = render(content(size))
            let strip = plan.boxes[.stats]!, route = plan.boxes[.route]!, place = plan.boxes[.place]!
            XCTAssertEqual(strip.midX, 540, accuracy: 0.5, "\(size) strip centred")
            XCTAssertEqual(render(content(size, badge: .some(nil))).boxes[.stats]!.height, story ? 72 : 64, accuracy: 0.01)
            XCTAssertEqual(plan.brand.maxY, story ? 1670 : 1016, accuracy: 0.5, "\(size) brand on the floor")
            XCTAssertEqual(plan.brand.maxX, 1016, accuracy: 0.5, "\(size) brand right")
            XCTAssertEqual(strip.maxY, plan.brand.minY - 16, accuracy: 0.5, "\(size) strip just above the brand")
            XCTAssertEqual(route.width, 486, accuracy: 0.5, "\(size) route 45%")
            XCTAssertTrue(route.minX < 540 && route.minY >= h / 2 - 200 && route.maxY <= strip.minY, "\(size) route lower-left")
            XCTAssertEqual(place.minX, 64)
            XCTAssertEqual(place.minY, story ? 274 : 64)
            let band = story ? CGRect(x: 0, y: 250, width: 1080, height: 1420) : CGRect(x: 0, y: 0, width: 1080, height: 1080)
            for b in [strip, place, plan.brand] { XCTAssertTrue(inside(b, band), "\(size) text in band \(b)") }
        }
    }

    func testDragsAreClampedTextOutOfTheStorySafeZonesRouteMayRunUnderThem() {
        let plan = render(content(.story), arrangement: StickerArrangement([
            .stats: StickerPlacement(center: CGPoint(x: -500, y: 40)),
            .place: StickerPlacement(center: CGPoint(x: 2000, y: 1900)),
            .route: StickerPlacement(center: CGPoint(x: 540, y: 1900), scale: 9),
        ]))
        let strip = plan.boxes[.stats]!, place = plan.boxes[.place]!, route = plan.boxes[.route]!
        XCTAssertEqual(strip.minY, 250, accuracy: 0.5)
        XCTAssertEqual(strip.minX, 0, accuracy: 1)
        XCTAssertEqual(place.maxY, 1670, accuracy: 0.5)
        XCTAssertEqual(place.maxX, 1080, accuracy: 0.5)
        XCTAssertEqual(route.width, 729, accuracy: 0.5, "scale capped at 1.5")
        XCTAssertEqual(route.maxY, 1920, accuracy: 0.5, "route runs to the canvas edge")
    }

    func testABadgeThatDoesNotFitBesideTheFiguresStacksAboveThem() {
        let long = ShareCardBadge(key: "longest_distance", headline: "Longest run of the whole year so far · 8.4 km", subline: "prev 7.6 km")
        let short = ShareCardBadge(key: "first_5k", headline: "First 5K", subline: nil)
        for size in ShareCardSize.allCases {
            let bare = render(content(size, badge: .some(nil))).boxes[.stats]!
            let stacked = render(content(size, badge: .some(long))).boxes[.stats]!
            let inline = render(content(size, badge: .some(short))).boxes[.stats]!
            XCTAssertGreaterThan(stacked.height, bare.height + 40, "\(size) long badge stacks")
            XCTAssertGreaterThanOrEqual(stacked.width, bare.width - 0.5, "\(size) stacked figures keep their width")
            XCTAssertEqual(inline.height, bare.height, accuracy: 0.01, "\(size) short badge sits inline")
            XCTAssertGreaterThan(inline.width, bare.width + 100, "\(size) inline strip is wider")
        }
    }

    func testPreviewAndExportShareOneLayoutAndResetGivesTheDefaults() {
        let c = content(.story)
        XCTAssertEqual(render(c).boxes, render(c, width: 540).boxes)
        XCTAssertEqual(render(c).boxes, render(c, arrangement: ShareCardRenderer.defaultStickers(c)).boxes)
        XCTAssertEqual(render(c, width: 540).image.height, 960)
    }

    func testPlaceOffDrawsNoStamp() {
        XCTAssertNil(render(content(place: nil)).boxes[.place])
    }

    // MARK: Pixels

    func testRouteOffDrawsNoRouteStickerAndNoRouteAnywhere() {
        let whole = CGRect(x: 0, y: 0, width: 1080, height: 1080)
        let off = render(content(route: false), photo: solid(0xFF000000))
        XCTAssertNil(off.boxes[.route])
        XCTAssertEqual(count(off.image, ShareCardColors.cyan, in: whole), 0)
        XCTAssertEqual(count(off.image, StickerColors.cyanDeep, in: whole), 0)
        XCTAssertGreaterThan(count(render(content(), photo: solid(0xFF000000)).image, ShareCardColors.cyan, in: whole), 2000)
    }

    func testTreatmentFollowsThePhotoBeneathEachStickerAndTheOverrideWins() {
        XCTAssertTrue(render(content(), photo: solid(0xFFFFFFFF)).treatments.values.allSatisfy { $0 == .light })
        XCTAssertTrue(render(content(), photo: solid(0xFF000000)).treatments.values.allSatisfy { $0 == .dark })
        // Bright sky over dark ground: the top-left stamp goes light, the bottom strip dark.
        let split = render(content(), photo: scene(400, 400, sky: 0xFFC8E1FA, ground: 0xFF1E281E))
        XCTAssertEqual(split.treatments[.place], .light)
        XCTAssertEqual(split.treatments[.stats], .dark)
        let forced = render(content(), photo: solid(0xFF000000), arrangement: StickerArrangement(override: .light))
        XCTAssertTrue(forced.treatments.values.allSatisfy { $0 == .light })
        XCTAssertGreaterThan(count(forced.image, StickerColors.cyanDeep, in: forced.boxes[.route]!), 1000)
    }

    func testStoryWithRouteOffLeavesTheSafeZonesAsThePhoto() {
        let image = render(content(.story, route: false), photo: solid(0xFF000000)).image
        let p = pixels(image)
        for y in Array(0..<250) + Array(1670..<1920) {
            for x in 0..<1080 where !near(p[y * 1080 + x], 0xFF000000, tolerance: 0) { return XCTFail("(\(x),\(y))") }
        }
    }

    func testGoldAppearsOnlyWithABadge() {
        let whole = CGRect(x: 0, y: 0, width: 1080, height: 1080)
        XCTAssertGreaterThan(count(render(content()).image, ShareCardColors.gold, in: whole), 300)
        XCTAssertEqual(count(render(content(badge: .some(nil))).image, ShareCardColors.gold, in: whole), 0)
    }

    func testThePhotoIsCentreCroppedNotStretched() {
        // A wide photo: red left third, green middle, blue right third. The square crop keeps only green.
        let wide = photo(900, 300) { c in
            for (i, argb) in [UInt32(0xFFFF0000), 0xFF00FF00, 0xFF0000FF].enumerated() {
                c.setFillColor(ShareCardColors.cg(argb)); c.fill(CGRect(x: i * 300, y: 0, width: 300, height: 300))
            }
        }
        let p = pixels(render(content(route: false, badge: .some(nil), place: nil), photo: wide).image)
        XCTAssertTrue(near(p[10 * 1080 + 10], 0xFF00FF00, tolerance: 2))
        XCTAssertTrue(near(p[10 * 1080 + 1070], 0xFF00FF00, tolerance: 2))
    }

    func testATinyPhotoStillDrawsTheStickers() {
        // Gemini's android#62 note on degenerate photos. A CGImage can't be 0×0, so 1×1 is the edge here.
        let empty = photo(1, 1) { _ in }
        XCTAssertNotNil(render(content(), photo: empty).boxes[.stats])
    }

    /// A contact sheet for review, written to the temporary directory; never asserted on.
    func testWritesAStickerContactSheet() throws {
        let day = scene(1200, 1600, sky: 0xFFB4D7F5, ground: 0xFF5A6E46)
        let dusk = scene(1200, 1600, sky: 0xFFE89A5C, ground: 0xFF2A2433)
        let night = scene(1200, 1600, sky: 0xFF101828, ground: 0xFF05070A)
        var cells: [CGImage] = []
        for photo in [day, dusk, night] {
            for size in ShareCardSize.allCases {
                for route in [true, false] {
                    cells.append(render(content(size, route: route, badge: route ? .none : .some(nil)), photo: photo, width: 360).image)
                }
            }
        }
        let de: [ShareCardField: ShareCardFigure] = [
            .distance: ShareCardFigure(label: "Distanz", value: "8,4 km"),
            .movingTime: ShareCardFigure(label: "Bewegungszeit", value: "49:46"),
            .effort: ShareCardFigure(label: "Tempo", value: "6:04 /km"),
        ]
        cells.append(render(content(.story, place: "Ulsoor-See", figures: de), photo: dusk, width: 360).image)
        cells.append(render(content(.story, place: "Ulsoor-See", figures: de), photo: dusk,
                            arrangement: StickerArrangement(override: .light), width: 360).image)
        let columns = 7, cellH = 640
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
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("task-421-sticker-sheet-ios.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, sheet.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        print("contact sheet: \(url.path)")
    }
}
