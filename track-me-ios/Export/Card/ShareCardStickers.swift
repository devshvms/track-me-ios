import CoreGraphics
import Foundation

/// TASK-421 Slice 2e-3: photo stickers (SCOPE_1.9.6 §11.3) on iOS. The twin of Android's
/// `ShareCardStickers.kt`, with the same numbers, so a sticker card looks the same from either phone.

/// The three movable stickers. The brand chip is fixed and is not one of them.
nonisolated enum StickerKind: CaseIterable { case route, stats, place }

/// §11.3 light / dark treatments, chosen per sticker from the photo beneath unless the rider overrides.
nonisolated enum StickerTreatment { case light, dark }

/// Where a sticker sits, as its centre in 1080-wide design units, and its scale. Only the route sticker
/// scales (0.5–1.5×); the others stay at 1. Studio drags write these; the renderer clamps them.
nonisolated struct StickerPlacement: Equatable {
    var center: CGPoint
    var scale: CGFloat = 1
}

nonisolated struct StickerArrangement: Equatable {
    var placements: [StickerKind: StickerPlacement]
    /// Nil: each sticker picks from the photo beneath it. Otherwise all three use this.
    var override: StickerTreatment?

    init(_ placements: [StickerKind: StickerPlacement] = [:], override: StickerTreatment? = nil) {
        self.placements = placements
        self.override = override
    }
}

/// The stickers as drawn: where each landed (design units, for hit-testing drags) and its treatment.
nonisolated struct StickerPlan {
    let image: CGImage
    let boxes: [StickerKind: CGRect]
    let treatments: [StickerKind: StickerTreatment]
    let brand: CGRect
}

nonisolated enum StickerColors {
    /// navy/800 #181A20 at 90%.
    static let darkPanel: UInt32 = 0xE6181A20
    static let darkText: UInt32 = 0xFFFFFFFF
    static let darkDot: UInt32 = 0xFF94A3B8
    /// White at 92%.
    static let lightPanel: UInt32 = 0xEBFFFFFF
    static let lightText: UInt32 = 0xFF1E293B
    static let lightDot: UInt32 = 0xFF64748B
    /// cyan/deep, the light treatment's route.
    static let cyanDeep: UInt32 = 0xFF0277B6
}

nonisolated enum StickerLayout {
    static let routeWidthFraction: CGFloat = 0.45
    static let minScale: CGFloat = 0.5
    static let maxScale: CGFloat = 1.5
    static let stripRadius: CGFloat = 28
    private static let gap: CGFloat = 24

    /// Mean luminance (0–1) at or above which the photo counts as light. A light photo gets the light
    /// treatment: the deep-cyan route and dark text carry the contrast, and the sticker sits in the
    /// photo's own tone rather than cutting a dark hole in a bright sky.
    static let lightPhotoLuminance: CGFloat = 0.5

    static func stripHeight(story: Bool) -> CGFloat { story ? 72 : 64 }
    static func stampHeight(story: Bool) -> CGFloat { story ? 56 : 48 }
    static func routeSide(scale: CGFloat) -> CGFloat { 1080 * routeWidthFraction * min(max(scale, minScale), maxScale) }

    /// The ceiling and floor a text sticker may occupy: the story safe zones, or the whole canvas.
    static func textBand(story: Bool) -> (top: CGFloat, bottom: CGFloat) {
        story ? (PostcardLayout.storySafe, 1920 - PostcardLayout.storySafe) : (0, 1080)
    }

    /// §11.3 defaults: the stat strip bottom-centre just above the fixed brand chip, the route sticker
    /// in the lower-left above it, the place stamp top-left (story: just below y 250). Positions are centres.
    static func defaults(_ content: ShareCardContent, stampWidth: CGFloat, stripHeight: CGFloat? = nil) -> StickerArrangement {
        let story = content.size == .story
        let height: CGFloat = story ? 1920 : 1080
        let margin = PostcardLayout.margin
        let stripH = stripHeight ?? Self.stripHeight(story: story)
        let floor = story ? height - PostcardLayout.storySafe : height - margin
        let stripBottom = floor - CardDrawScope.brandChipHeight - 16
        let side = routeSide(scale: 1)
        let routeBottom = stripBottom - stripH - gap
        let stampTop = story ? PostcardLayout.storySafe + gap : margin
        var placements: [StickerKind: StickerPlacement] = [.stats: StickerPlacement(center: CGPoint(x: 540, y: stripBottom - stripH / 2))]
        if content.route != nil {
            placements[.route] = StickerPlacement(center: CGPoint(x: margin + side / 2, y: routeBottom - side / 2))
        }
        if content.placeLine != nil {
            placements[.place] = StickerPlacement(center: CGPoint(x: margin + stampWidth / 2, y: stampTop + stampHeight(story: story) / 2))
        }
        return StickerArrangement(placements)
    }

    /// Keeps a sticker of `width` × `height` on the canvas. Text stickers also stay out of the story safe
    /// zones (§11.0); the route may run under them, like the photo.
    static func clampCenter(_ center: CGPoint, width: CGFloat, height: CGFloat, story: Bool, text: Bool) -> CGPoint {
        let band = text ? textBand(story: story) : (top: 0, bottom: story ? 1920 : 1080)
        let halfW = min(width, 1080) / 2
        let halfH = min(height, band.bottom - band.top) / 2
        return CGPoint(x: min(max(center.x, halfW), 1080 - halfW),
                       y: min(max(center.y, band.top + halfH), band.bottom - halfH))
    }

    static func treatment(luminance: CGFloat) -> StickerTreatment {
        luminance >= lightPhotoLuminance ? .light : .dark
    }
}

/// Mean luminance (0–1) of an RGBA8 context's pixels under `box` (design units), on a coarse grid.
nonisolated func meanLuminance(_ context: CGContext, box: CGRect, u: CGFloat) -> CGFloat {
    guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return 0 }
    let w = context.width, h = context.height, row = context.bytesPerRow
    let left = min(max(Int(box.minX * u), 0), w - 1)
    let right = min(max(Int(box.maxX * u), left + 1), w)
    let top = min(max(Int(box.minY * u), 0), h - 1)
    let bottom = min(max(Int(box.maxY * u), top + 1), h)
    let step = max(1, min(right - left, bottom - top) / 24)
    var sum = 0.0
    var n = 0
    // A bitmap context's first row in memory is the top of the image: y-down, like the design space.
    for y in stride(from: top, to: bottom, by: step) {
        for x in stride(from: left, to: right, by: step) {
            let p = y * row + x * 4
            sum += (0.2126 * Double(data[p]) + 0.7152 * Double(data[p + 1]) + 0.0722 * Double(data[p + 2])) / 255
            n += 1
        }
    }
    return n == 0 ? 0 : CGFloat(sum / Double(n))
}

/// The strip's measured shape: the badge (if any) on its left end, then up to 3 figures with dots between.
nonisolated struct StripShape {
    let width: CGFloat
    let height: CGFloat
    let panelWidth: CGFloat
    let panelHeight: CGFloat
    let badgeWidth: CGFloat
    /// The badge and figures don't fit side by side: the badge sits above the strip's left end.
    let stacked: Bool
    let figures: [ShareCardFigure]
    let valueSize: CGFloat
}

private let stripPad: CGFloat = 28
private let stripDotGap: CGFloat = 36
private let badgeGap: CGFloat = 12
/// Room text may take beyond its measured width when drawn at a non-design scale.
private let slack: CGFloat = 24

extension ShareCardRenderer {
    /// Entry point next to `renderPostcard` and `renderReceipt`.
    static func renderStickers(
        _ content: ShareCardContent,
        photo: CGImage,
        arrangement: StickerArrangement = StickerArrangement(),
        widthPx: Int? = nil,
        mark: CGImage? = nil
    ) -> StickerPlan? {
        precondition(content.composition == .photoStickers, "renderStickers got \(content.composition)")
        var result: (boxes: [StickerKind: CGRect], treatments: [StickerKind: StickerTreatment], brand: CGRect)?
        let image = draw(content, widthPx: widthPx) { scope in
            result = scope.drawStickers(content, photo: photo, arrangement: arrangement, mark: mark)
        }
        guard let image, let result else { return nil }
        return StickerPlan(image: image, boxes: result.boxes, treatments: result.treatments, brand: result.brand)
    }

    /// The default arrangement for `content`, for the studio's Reset positions.
    static func defaultStickers(_ content: ShareCardContent) -> StickerArrangement {
        let scope = CardDrawScope.measuring()
        let story = content.size == .story
        return StickerLayout.defaults(content, stampWidth: scope.placeStampWidth(content, story: story),
                                      stripHeight: scope.measureStrip(content, story: story).height)
    }
}

extension CardDrawScope {
    /// A scope at the 1080 design scale that only measures: geometry measured here is the same for a 540 px
    /// preview and the export (text measures a little differently at other scales; drawing leaves slack).
    static func measuring() -> CardDrawScope {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return CardDrawScope(context: context, u: 1)
    }

    /// The photo, centre-cropped to fill the canvas. Only pixels are drawn: nothing of its metadata.
    func drawPhoto(_ photo: CGImage, height: CGFloat) {
        guard photo.width > 0, photo.height > 0 else { return }
        let target = 1080 / height
        let source = CGFloat(photo.width) / CGFloat(photo.height)
        let crop: CGRect
        if source > target {
            let w = (CGFloat(photo.height) * target).rounded()
            crop = CGRect(x: ((CGFloat(photo.width) - w) / 2).rounded(.down), y: 0, width: w, height: CGFloat(photo.height))
        } else {
            let h = (CGFloat(photo.width) / target).rounded()
            crop = CGRect(x: 0, y: ((CGFloat(photo.height) - h) / 2).rounded(.down), width: CGFloat(photo.width), height: h)
        }
        context.saveGState()
        context.interpolationQuality = .high
        image(photo.cropping(to: crop) ?? photo, in: CGRect(x: 0, y: 0, width: 1080, height: height))
        context.restoreGState()
    }

    /// The photo fills the canvas; the route sticker (route on), the stat strip (badge on its left end) and
    /// the place stamp (place on) sit where `arrangement` says, clamped; the brand chip is fixed bottom-right.
    func drawStickers(_ content: ShareCardContent, photo: CGImage, arrangement: StickerArrangement, mark: CGImage?)
        -> (boxes: [StickerKind: CGRect], treatments: [StickerKind: StickerTreatment], brand: CGRect) {
        let story = content.size == .story
        let height: CGFloat = story ? 1920 : 1080
        let sizes = PostcardLayout.sizes(story: story)
        drawPhoto(photo, height: height)
        let measure = CardDrawScope.measuring()
        let stampWidth = measure.placeStampWidth(content, story: story)
        let strip = measure.measureStrip(content, story: story)
        let defaults = StickerLayout.defaults(content, stampWidth: stampWidth, stripHeight: strip.height)
        func placement(_ kind: StickerKind) -> StickerPlacement? { arrangement.placements[kind] ?? defaults.placements[kind] }
        func box(_ c: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h) }

        // Measure every sticker first, so treatments come from the photo alone, not from other stickers.
        var boxes: [StickerKind: CGRect] = [:]
        if content.route != nil, let p = placement(.route) {
            let side = StickerLayout.routeSide(scale: p.scale)
            boxes[.route] = box(StickerLayout.clampCenter(p.center, width: side, height: side, story: story, text: false), side, side)
        }
        if let p = placement(.stats) {
            boxes[.stats] = box(StickerLayout.clampCenter(p.center, width: strip.width, height: strip.height, story: story, text: true),
                                strip.width, strip.height)
        }
        if content.placeLine != nil, let p = placement(.place) {
            let h = StickerLayout.stampHeight(story: story)
            boxes[.place] = box(StickerLayout.clampCenter(p.center, width: stampWidth, height: h, story: story, text: true), stampWidth, h)
        }
        var treatments: [StickerKind: StickerTreatment] = [:]
        for (kind, b) in boxes {
            treatments[kind] = arrangement.override ?? StickerLayout.treatment(luminance: meanLuminance(context, box: b, u: u))
        }

        if let b = boxes[.route], let t = treatments[.route] { drawRouteSticker(content, box: b, treatment: t, story: story) }
        if let b = boxes[.stats], let t = treatments[.stats] { drawStrip(content, box: b, shape: strip, treatment: t, sizes: sizes) }
        if let b = boxes[.place], let t = treatments[.place] { drawPlaceStamp(content.placeLine ?? "", box: b, treatment: t, story: story) }
        let floor = story ? height - PostcardLayout.storySafe : height - PostcardLayout.margin
        let brand = drawBrandRow(bottom: floor, mark: mark, mapMarkWidth: 0, alignRight: 1080 - PostcardLayout.margin)
        return (boxes, treatments, brand)
    }

    private func drawRouteSticker(_ content: ShareCardContent, box: CGRect, treatment: StickerTreatment, story: Bool) {
        guard let route = content.route else { return }
        let scale = box.width / StickerLayout.routeSide(scale: 1)
        let pad = 24 * scale
        guard let projection = RouteProjection.fit(route.runs.flatMap { $0 } + route.joins.flatMap { $0 },
                                                   in: rect(box.insetBy(dx: pad, dy: pad))) else { return }
        let light = treatment == .light
        drawRoute(runs: route.runs.map(projection.project), joins: route.joins.map(projection.project),
                  stroke: (story ? 12 : 10) * min(max(scale, 0.75), 1.25),
                  lineColor: light ? StickerColors.cyanDeep : ShareCardColors.cyan,
                  casingColor: light ? ShareCardColors.white : ShareCardColors.navy900)
    }

    func measureStrip(_ content: ShareCardContent, story: Bool) -> StripShape {
        let sizes = PostcardLayout.sizes(story: story)
        let figures = Array(content.figures.prefix(PostcardLayout.maxFigures))
        let valueSize: CGFloat = story ? 36 : 32
        let figuresWidth = figures.map { figureWidth($0.value, size: valueSize) }.reduce(0, +) + stripDotGap * CGFloat(max(figures.count - 1, 0))
        let panel = stripPad * 2 + figuresWidth
        let room = 1080 - 2 * PostcardLayout.margin
        let stripHeight = StickerLayout.stripHeight(story: story)
        guard let badge = content.badge else {
            return StripShape(width: min(room, panel), height: stripHeight, panelWidth: min(room, panel), panelHeight: stripHeight,
                              badgeWidth: 0, stacked: false, figures: figures, valueSize: valueSize)
        }
        let full = drawBadge(badge, origin: .zero, sizes: sizes, maxWidth: room, draw: false)
        if panel + badgeGap + full <= room {
            return StripShape(width: panel + badgeGap + full, height: stripHeight, panelWidth: panel, panelHeight: stripHeight,
                              badgeWidth: full, stacked: false, figures: figures, valueSize: valueSize)
        }
        let panelWidth = min(room, panel)
        return StripShape(width: max(panelWidth, full), height: sizes.badgeHeight + badgeGap + stripHeight, panelWidth: panelWidth,
                          panelHeight: stripHeight, badgeWidth: full, stacked: true, figures: figures, valueSize: valueSize)
    }

    private func figureWidth(_ value: String, size: CGFloat) -> CGFloat {
        let (number, unit) = splitFigureValue(value)
        let n = measure(number, font(size, weight: 700, tabular: true)) / u
        let w = unit.map { measure(" \($0)", font(size * 0.6, weight: 500)) / u } ?? 0
        return n + w
    }

    private func drawStrip(_ content: ShareCardContent, box: CGRect, shape: StripShape, treatment: StickerTreatment, sizes: PostcardLayout.Sizes) {
        let light = treatment == .light
        let ink = light ? StickerColors.lightText : StickerColors.darkText
        var left = box.minX
        let stripTop = box.maxY - shape.panelHeight
        if let badge = content.badge, shape.badgeWidth > 0 {
            if shape.stacked {
                drawBadge(badge, origin: CGPoint(x: left, y: box.minY), sizes: sizes, maxWidth: shape.badgeWidth + slack)
            } else {
                drawBadge(badge, origin: CGPoint(x: left, y: stripTop + (shape.panelHeight - sizes.badgeHeight) / 2), sizes: sizes,
                          maxWidth: shape.badgeWidth + slack)
                left += shape.badgeWidth + badgeGap
            }
        }
        let panel = CGRect(x: left, y: stripTop, width: shape.panelWidth, height: shape.panelHeight)
        fill(panel, light ? StickerColors.lightPanel : StickerColors.darkPanel, radius: StickerLayout.stripRadius)
        let midY = panel.midY
        let baseline = midY + shape.valueSize * 0.36
        var x = left + stripPad
        let right = panel.maxX - stripPad + slack
        let numberFont = font(shape.valueSize, weight: 700, tabular: true)
        let unitFont = font(shape.valueSize * 0.6, weight: 500)
        for (i, figure) in shape.figures.enumerated() {
            if i > 0 {
                let r = px(3)
                context.setFillColor(ShareCardColors.cg(light ? StickerColors.lightDot : StickerColors.darkDot))
                context.fillEllipse(in: CGRect(x: px(x - stripDotGap / 2) - r, y: px(midY) - r, width: 2 * r, height: 2 * r))
            }
            let (number, unit) = splitFigureValue(figure.value)
            let shown = ellipsize(number, numberFont, maxWidth: max(right - x, 0))
            text(shown, x: x, baseline: baseline, font: numberFont, color: ink)
            x += measure(shown, numberFont) / u
            if let unit {
                let unitShown = ellipsize(" \(unit)", unitFont, maxWidth: max(right - x, 0))
                text(unitShown, x: x, baseline: baseline, font: unitFont, color: ink)
                x += measure(unitShown, unitFont) / u
            }
            x += stripDotGap
        }
    }

    func placeStampWidth(_ content: ShareCardContent, story: Bool) -> CGFloat {
        guard let place = content.placeLine else { return 0 }
        let width = measure(place, font(story ? 30 : 26, weight: 500)) / u
        return min(width + 2 * 20, 1080 * 0.6)
    }

    private func drawPlaceStamp(_ place: String, box: CGRect, treatment: StickerTreatment, story: Bool) {
        let light = treatment == .light
        let size: CGFloat = story ? 30 : 26
        fill(box, light ? StickerColors.lightPanel : StickerColors.darkPanel, radius: box.height / 2)
        let textFont = font(size, weight: 500)
        text(ellipsize(place, textFont, maxWidth: box.width - 40 + slack), x: box.minX + 20, baseline: box.midY + size * 0.36,
             font: textFont, color: light ? StickerColors.lightText : StickerColors.darkText)
    }
}
