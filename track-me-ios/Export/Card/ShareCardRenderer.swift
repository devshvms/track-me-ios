import CoreGraphics
import CoreText
import Foundation

/// SCOPE_1.9.6 §11.0 colours. The twin of Android's `ShareCardColors`.
nonisolated enum ShareCardColors {
    static let navy900: UInt32 = 0xFF12161C
    static let navy700: UInt32 = 0xFF23272F
    static let text: UInt32 = 0xFFF8FAFC
    static let muted: UInt32 = 0xFF94A3B8
    static let gold: UInt32 = 0xFFE9B44C
    static let cyan: UInt32 = 0xFF29B6F6
    static let white: UInt32 = 0xFFFFFFFF
    /// `navy900` at 90%, the badge and brand-chip fill.
    static let navy900At90: UInt32 = 0xE612161C

    static func cg(_ argb: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((argb >> 16) & 0xFF) / 255,
            green: CGFloat((argb >> 8) & 0xFF) / 255,
            blue: CGFloat(argb & 0xFF) / 255,
            alpha: CGFloat((argb >> 24) & 0xFF) / 255
        )
    }
}

/// The captured basemap with the route already projected into its pixels. The iOS twin of Android's
/// `MapBackdrop`, in CoreGraphics so the card renders without UIKit (and so it can be tested on a Mac).
nonisolated struct CardBackdrop {
    let image: CGImage
    let runs: [[CGPoint]]
    let joins: [[CGPoint]]
    /// The width, in the image's pixels, that Apple's mark takes at the bottom-left.
    var attributionWidth: CGFloat = 0
}

/// Where everything on the route postcard goes, in 1080-wide design units (SCOPE_1.9.6 §11.1). The
/// exact twin of Android's `PostcardLayout`, so a card looks the same from either phone.
nonisolated struct PostcardLayout: Equatable {
    nonisolated struct Sizes: Equatable {
        let title: CGFloat
        let value: CGFloat
        let label: CGFloat
        let meta: CGFloat
        let hero: CGFloat
        let badgeHeight: CGFloat
        let badgeText: CGFloat
        let stroke: CGFloat
    }

    static let margin: CGFloat = 64
    static let storySafe: CGFloat = 250
    static let maxFigures = 3

    let story: Bool
    let mapArea: CGRect
    /// Nil when the route is off: there is nothing to fit.
    let routeBox: CGRect?
    let footer: CGRect
    /// Route off: the first figure, drawn large in the map area and dropped from the footer.
    let hero: ShareCardFigure?
    let footerFigures: [ShareCardFigure]
    let badgeOrigin: CGPoint?
    let titleBaseline: CGFloat
    let titleLineHeight: CGFloat
    let figureLabelBaseline: CGFloat
    let figureValueBaseline: CGFloat
    let sizes: Sizes

    static func sizes(story: Bool) -> Sizes {
        story
            ? Sizes(title: 52, value: 88, label: 30, meta: 30, hero: 200, badgeHeight: 64, badgeText: 30, stroke: 12)
            : Sizes(title: 44, value: 72, label: 26, meta: 26, hero: 160, badgeHeight: 56, badgeText: 26, stroke: 10)
    }

    init(_ content: ShareCardContent) {
        let story = content.size == .story
        let sizes = Self.sizes(story: story)
        let mapBottom: CGFloat = story ? 1240 : 720
        let footerBottom: CGFloat = story ? 1920 - Self.storySafe : 1080
        let topPadding: CGFloat = story ? 48 : 40
        let figures = Array(content.figures.prefix(Self.maxFigures))
        let routeOn = content.route != nil
        let badge = content.badge != nil
        let m = Self.margin
        if !routeOn {
            routeBox = nil
        } else if story {
            routeBox = CGRect(x: m, y: Self.storySafe, width: 1080 - 2 * m, height: 1176 - Self.storySafe)
        } else {
            let top: CGFloat = badge ? 140 : m
            routeBox = CGRect(x: m, y: top, width: 1080 - 2 * m, height: 656 - top)
        }
        // Figures sit on the footer's floor; the title and meta line hang from its top.
        let labelBaseline = footerBottom - (story ? 40 : m)
        self.story = story
        mapArea = CGRect(x: 0, y: 0, width: 1080, height: mapBottom)
        footer = CGRect(x: 0, y: mapBottom, width: 1080, height: (story ? 1920 : 1080) - mapBottom)
        hero = routeOn ? nil : figures.first
        footerFigures = routeOn ? figures : Array(figures.dropFirst())
        badgeOrigin = !badge ? nil : story ? CGPoint(x: m, y: Self.storySafe + 20) : CGPoint(x: 48, y: 48)
        titleBaseline = mapBottom + topPadding + sizes.title
        titleLineHeight = sizes.title * 1.2
        figureLabelBaseline = labelBaseline
        figureValueBaseline = labelBaseline - sizes.label - 14
        self.sizes = sizes
    }
}

/// "6:04 /km" → ("6:04", "/km"); a value with no unit stays whole.
nonisolated func splitFigureValue(_ value: String) -> (number: String, unit: String?) {
    guard let space = value.firstIndex(of: " "), space != value.startIndex,
          value.index(after: space) != value.endIndex else { return (value, nil) }
    return (String(value[..<space]), String(value[value.index(after: space)...]))
}

/// The footer's single meta line: date · place · the rider's condition, marked as their note.
nonisolated func postcardMetaLine(_ content: ShareCardContent, yourNote: (String) -> String) -> String? {
    let parts = [content.dateLine, content.placeLine, content.conditionLine.map(yourNote)]
        .compactMap { $0 }
        .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// TASK-421 Slice 2e: the share cards on iOS, drawn from a `ShareCardContent`, the only thing a renderer
/// is given. Preview and saved file call this with the same content and differ only in `widthPx`, so the
/// preview is the export (`EXPORT_SHARE_CONTRACTS.md`).
nonisolated enum ShareCardRenderer {
    static let designWidth: CGFloat = 1080

    /// `conditionNote` is the localised "%@ (your note)" template: the condition reads as the rider's note.
    static func renderPostcard(
        _ content: ShareCardContent,
        widthPx: Int? = nil,
        backdrop: CardBackdrop? = nil,
        mark: CGImage? = nil,
        conditionNote: String
    ) -> CGImage? {
        precondition(content.composition == .postcard, "renderPostcard got \(content.composition)")
        return draw(content, widthPx: widthPx) { scope in
            scope.drawPostcard(content, layout: PostcardLayout(content), backdrop: backdrop, mark: mark) { note in
                String(format: conditionNote, locale: .current, note)
            }
        }
    }

    /// An sRGB bitmap context flipped to y-down design space, as Android's canvas is.
    static func draw(_ content: ShareCardContent, widthPx: Int?, _ body: (CardDrawScope) -> Void) -> CGImage? {
        let canvas = content.size.canvas
        let width = max(1, widthPx ?? Int(canvas.pixelSize.width))
        let height = max(1, Int(CGFloat(width) / canvas.aspect))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        body(CardDrawScope(context: context, u: CGFloat(width) / designWidth))
        return context.makeImage()
    }
}

/// Drawing in design units on a y-down context. The twin of Android's `CardScope`.
nonisolated final class CardDrawScope {
    enum Align { case left, center, right }

    let context: CGContext
    let u: CGFloat

    init(context: CGContext, u: CGFloat) {
        self.context = context
        self.u = u
    }

    func px(_ value: CGFloat) -> CGFloat { value * u }
    func rect(_ box: CGRect) -> CGRect { CGRect(x: px(box.minX), y: px(box.minY), width: px(box.width), height: px(box.height)) }

    func fill(_ box: CGRect, _ color: UInt32, radius: CGFloat = 0) {
        context.setFillColor(ShareCardColors.cg(color))
        if radius > 0 {
            context.addPath(CGPath(roundedRect: rect(box), cornerWidth: px(radius), cornerHeight: px(radius), transform: nil))
            context.fillPath()
        } else {
            context.fill(rect(box))
        }
    }

    // MARK: Type

    /// Inter at a variable weight, as the app registers it; the system font if Inter is missing.
    func font(_ size: CGFloat, weight: CGFloat, tabular: Bool = false) -> CTFont {
        // 'wght', and 'opsz' pinned to the design size: left to CoreText, the optical size follows the drawn
        // point size, so a 540 px preview set a looser design than the export and measured up to 5% wider.
        let variation = [0x77676874: weight, 0x6F70737A: min(max(size, 14), 32)] as CFDictionary
        var attributes: [CFString: Any] = [kCTFontFamilyNameAttribute: "Inter", kCTFontVariationAttribute: variation]
        if tabular {
            attributes[kCTFontFeatureSettingsAttribute] = [[
                kCTFontFeatureTypeIdentifierKey: kNumberSpacingType,
                kCTFontFeatureSelectorIdentifierKey: kMonospacedNumbersSelector,
            ]] as CFArray
        }
        let descriptor = CTFontDescriptorCreateWithAttributes(attributes as CFDictionary)
        let inter = CTFontCreateWithFontDescriptor(descriptor, px(size), nil)
        if (CTFontCopyFamilyName(inter) as String) == "Inter" { return inter }
        return CTFontCreateUIFontForLanguage(weight >= 600 ? .emphasizedSystem : .system, px(size), nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, px(size), nil)
    }

    func line(_ value: String, _ font: CTFont, _ color: UInt32) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ShareCardColors.cg(color),
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: attributes))
    }

    /// Width in device pixels.
    func measure(_ value: String, _ font: CTFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line(value, font, ShareCardColors.white), nil, nil, nil))
    }

    /// Draws with its baseline at `baseline` (design units).
    func text(_ value: String, x: CGFloat, baseline: CGFloat, font: CTFont, color: UInt32, align: Align = .left) {
        guard !value.isEmpty else { return }
        let drawn = line(value, font, color)
        let width = CGFloat(CTLineGetTypographicBounds(drawn, nil, nil, nil))
        let originX: CGFloat
        switch align {
        case .left: originX = px(x)
        case .center: originX = px(x) - width / 2
        case .right: originX = px(x) - width
        }
        context.textPosition = CGPoint(x: originX, y: px(baseline))
        CTLineDraw(drawn, context)
    }

    /// Shortens `value` with an ellipsis until it fits `maxWidth` design units.
    func ellipsize(_ value: String, _ font: CTFont, maxWidth: CGFloat) -> String {
        let limit = px(maxWidth)
        if measure(value, font) <= limit { return value }
        var chars = Array(value)
        while chars.count > 1 && measure(String(chars).trimmingCharacters(in: .whitespaces) + "…", font) > limit {
            chars.removeLast()
        }
        return String(chars).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Labels never wrap: they shrink to `floor`, then ellipsize (§11.0).
    func shrinkThenEllipsize(_ value: String, size: CGFloat, floor: CGFloat, maxWidth: CGFloat, weight: CGFloat) -> (String, CTFont) {
        var s = size
        var f = font(s, weight: weight)
        while s > floor && measure(value, f) > px(maxWidth) {
            s -= 1
            f = font(s, weight: weight)
        }
        return (ellipsize(value, f, maxWidth: maxWidth), f)
    }

    /// Up to `maxLines` lines, breaking at spaces; the last line ellipsizes.
    func wrap(_ value: String, _ font: CTFont, maxWidth: CGFloat, maxLines: Int) -> [String] {
        let limit = px(maxWidth)
        let words = value.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var lines: [String] = []
        var current = ""
        var index = 0
        while index < words.count && lines.count < maxLines - 1 {
            let candidate = current.isEmpty ? words[index] : current + " " + words[index]
            if measure(candidate, font) <= limit || current.isEmpty {
                current = candidate
                index += 1
            } else {
                lines.append(current)
                current = ""
            }
        }
        let rest = ([current] + words.dropFirst(index)).filter { !$0.isEmpty }.joined(separator: " ")
        if !rest.isEmpty { lines.append(ellipsize(rest, font, maxWidth: maxWidth)) }
        return lines.map { measure($0, font) > limit ? ellipsize($0, font, maxWidth: maxWidth) : $0 }
    }

    /// A value with its unit at 60% (§11.0), shrunk as one until it fits `maxWidth`.
    func drawValue(_ value: String, left: CGFloat, baseline: CGFloat, size: CGFloat, maxWidth: CGFloat, align: Align = .left, color: UInt32 = ShareCardColors.text) {
        let (number, unit) = splitFigureValue(value)
        var s = size
        func span() -> CGFloat {
            measure(number, font(s, weight: 700, tabular: true)) + (unit.map { px(s * 0.12) + measure($0, font(s * 0.6, weight: 500)) } ?? 0)
        }
        while s > size * 0.5 && span() > px(maxWidth) { s -= 2 }
        let width = span() / u
        let x = align == .center ? left - width / 2 : left
        let numberFont = font(s, weight: 700, tabular: true)
        text(number, x: x, baseline: baseline, font: numberFont, color: color)
        if let unit {
            text(unit, x: x + measure(number, numberFont) / u + s * 0.12, baseline: baseline, font: font(s * 0.6, weight: 500), color: color)
        }
    }

    // MARK: Pieces

    /// Draws the badge pill at `origin` and returns its width in design units; `draw` false only measures.
    @discardableResult
    func drawBadge(_ badge: ShareCardBadge, origin: CGPoint, sizes: PostcardLayout.Sizes,
                   maxWidth: CGFloat? = nil, draw: Bool = true) -> CGFloat {
        let height = sizes.badgeHeight
        let padding: CGFloat = 20
        let glyph = height * 0.42
        let headlineFont = font(sizes.badgeText, weight: 600)
        let sublineFont = font(sizes.badgeText, weight: 500)
        let limit = maxWidth ?? (1080 - origin.x - PostcardLayout.margin)
        let textLeft = origin.x + padding + glyph + 14
        let headline = ellipsize(badge.headline, headlineFont, maxWidth: limit - (textLeft - origin.x) - padding)
        let headlineWidth = measure(headline, headlineFont) / u
        let room = limit - (textLeft - origin.x) - headlineWidth - 14 - padding
        let subline = badge.subline.flatMap { room > 80 ? ellipsize($0, sublineFont, maxWidth: room) : nil }
        let sublineWidth = subline.map { 14 + measure($0, sublineFont) / u } ?? 0
        let right = textLeft + headlineWidth + sublineWidth + padding
        guard draw else { return right - origin.x }
        let pill = CGRect(x: origin.x, y: origin.y, width: right - origin.x, height: height)
        fill(pill, ShareCardColors.navy900At90, radius: height / 2)
        context.addPath(CGPath(roundedRect: rect(pill), cornerWidth: px(height / 2), cornerHeight: px(height / 2), transform: nil))
        context.setStrokeColor(ShareCardColors.cg(ShareCardColors.gold))
        context.setLineWidth(px(2))
        context.strokePath()
        drawMedal(cx: origin.x + padding + glyph / 2, cy: origin.y + height / 2, size: glyph)
        let baseline = origin.y + height / 2 + sizes.badgeText * 0.36
        text(headline, x: textLeft, baseline: baseline, font: headlineFont, color: ShareCardColors.gold)
        if let subline {
            text(subline, x: textLeft + headlineWidth + 14, baseline: baseline, font: sublineFont, color: ShareCardColors.muted)
        }
        return right - origin.x
    }

    /// A vector medal: a disc hanging from a two-tailed ribbon. No emoji (§11.0).
    private func drawMedal(cx: CGFloat, cy: CGFloat, size: CGFloat) {
        let r = size * 0.32
        let discY = cy + size * 0.16
        let ribbon = CGMutablePath()
        ribbon.move(to: CGPoint(x: px(cx - r), y: px(cy - size / 2)))
        ribbon.addLine(to: CGPoint(x: px(cx - r * 0.25), y: px(discY - r)))
        ribbon.addLine(to: CGPoint(x: px(cx + r * 0.25), y: px(discY - r)))
        ribbon.addLine(to: CGPoint(x: px(cx + r), y: px(cy - size / 2)))
        ribbon.addLine(to: CGPoint(x: px(cx + r * 0.45), y: px(cy - size / 2)))
        ribbon.addLine(to: CGPoint(x: px(cx), y: px(discY - r * 1.4)))
        ribbon.addLine(to: CGPoint(x: px(cx - r * 0.45), y: px(cy - size / 2)))
        ribbon.closeSubpath()
        context.setFillColor(ShareCardColors.cg(ShareCardColors.gold))
        context.addPath(ribbon)
        context.fillPath()
        context.fillEllipse(in: CGRect(x: px(cx - r), y: px(discY - r), width: px(2 * r), height: px(2 * r)))
        context.setFillColor(ShareCardColors.cg(ShareCardColors.navy900))
        context.fillEllipse(in: CGRect(x: px(cx - r / 2), y: px(discY - r / 2), width: px(r), height: px(r)))
    }

    /// Draws an image right side up into `box` (design units) on the flipped context.
    func image(_ image: CGImage, in box: CGRect) {
        let target = rect(box)
        context.saveGState()
        context.translateBy(x: target.minX, y: target.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        context.restoreGState()
    }

    static let brandChipHeight: CGFloat = 56

    /// "Apple Maps | TrackMe": the chip sits right of the map's mark, or right-aligned at `alignRight`.
    @discardableResult
    func drawBrandRow(bottom: CGFloat, mark: CGImage?, mapMarkWidth: CGFloat, inset: CGFloat = 16, alignRight: CGFloat? = nil) -> CGRect {
        let chipHeight = Self.brandChipHeight
        let top = bottom - chipHeight
        let markSize: CGFloat = 40
        let domainFont = font(24, weight: 500)
        let domain = "trackme.shvms.in"
        let markWidth: CGFloat = mark != nil ? markSize + 10 : 0
        let width = 12 + markWidth + measure(domain, domainFont) / u + 14
        let left = alignRight.map { $0 - width } ?? (inset + (mapMarkWidth > 0 ? mapMarkWidth / u + 12 : 0))
        let chip = CGRect(x: left, y: top, width: width, height: chipHeight)
        fill(chip, ShareCardColors.navy900At90, radius: chipHeight / 2)
        if let mark {
            image(mark, in: CGRect(x: left + 12, y: top + (chipHeight - markSize) / 2, width: markSize, height: markSize))
        }
        text(domain, x: left + 12 + markWidth, baseline: top + chipHeight / 2 + 24 * 0.36, font: domainFont, color: ShareCardColors.text)
        return chip
    }

    /// §11.0: a line with a 3 px casing and round joins; start dot ringed white, white finish dot ringed navy.
    /// Points are device pixels.
    func drawRoute(runs: [[CGPoint]], joins: [[CGPoint]], stroke design: CGFloat,
                   lineColor: UInt32 = ShareCardColors.cyan, casingColor: UInt32 = ShareCardColors.navy900) {
        let stroke = px(design)
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)
        // A gap in the recording is drawn as dots, so it never reads as a road that was travelled.
        context.setStrokeColor(ShareCardColors.cg(lineColor).copy(alpha: 150.0 / 255) ?? ShareCardColors.cg(lineColor))
        context.setLineWidth(stroke * 0.6)
        context.setLineDash(phase: 0, lengths: [0.1, stroke * 1.8])
        for join in joins where join.count >= 2 { context.addPath(path(join, stroke: stroke)) ; context.strokePath() }
        context.setLineDash(phase: 0, lengths: [])
        let paths = runs.filter { $0.count >= 2 }.map { path($0, stroke: stroke) }
        context.setStrokeColor(ShareCardColors.cg(casingColor))
        context.setLineWidth(stroke + px(6))
        for p in paths { context.addPath(p); context.strokePath() }
        context.setStrokeColor(ShareCardColors.cg(lineColor))
        context.setLineWidth(stroke)
        for p in paths { context.addPath(p); context.strokePath() }
        context.restoreGState()
        guard let start = runs.first(where: { !$0.isEmpty })?.first, let finish = runs.last(where: { !$0.isEmpty })?.last else { return }
        let radius = px(9)
        let ring = px(3)
        func dot(_ c: CGPoint, _ r: CGFloat, _ color: UInt32) {
            context.setFillColor(ShareCardColors.cg(color))
            context.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        }
        dot(finish, radius + ring, ShareCardColors.navy900)
        dot(finish, radius, ShareCardColors.white)
        dot(start, radius + ring, ShareCardColors.white)
        dot(start, radius, lineColor)
    }

    private func path(_ points: [CGPoint], stroke: CGFloat) -> CGPath {
        let kept = TemplateGeometry.decimate(points, minStep: max(1, min(stroke * 0.35, 4)))
        let path = CGMutablePath()
        path.move(to: points[kept[0]])
        for k in kept.dropFirst() { path.addLine(to: points[k]) }
        return path
    }

    // MARK: Postcard

    func drawPostcard(_ content: ShareCardContent, layout: PostcardLayout, backdrop: CardBackdrop?, mark: CGImage?, yourNote: (String) -> String) {
        let sizes = layout.sizes
        fill(CGRect(x: 0, y: 0, width: 1080, height: layout.story ? 1920 : 1080), ShareCardColors.navy900)

        // Map area. A basemap only ever comes with the route: route off leaves no map cue (§11.0).
        let mapRect = rect(layout.mapArea)
        var mapMarkWidth: CGFloat = 0
        if let route = content.route, let routeBox = layout.routeBox {
            if let backdrop {
                image(backdrop.image, in: layout.mapArea)
                let sx = mapRect.width / CGFloat(backdrop.image.width)
                let sy = mapRect.height / CGFloat(backdrop.image.height)
                func scaled(_ lines: [[CGPoint]]) -> [[CGPoint]] {
                    lines.map { $0.map { CGPoint(x: mapRect.minX + $0.x * sx, y: mapRect.minY + $0.y * sy) } }
                }
                drawRoute(runs: scaled(backdrop.runs), joins: scaled(backdrop.joins), stroke: sizes.stroke)
                mapMarkWidth = backdrop.attributionWidth * sx
            } else {
                fill(layout.mapArea, ShareCardColors.navy700)
                let padded = rect(routeBox.insetBy(dx: 48, dy: 48))
                if let projection = RouteProjection.fit(route.runs.flatMap { $0 } + route.joins.flatMap { $0 }, in: padded) {
                    drawRoute(runs: route.runs.map(projection.project), joins: route.joins.map(projection.project), stroke: sizes.stroke)
                }
            }
        } else {
            fill(layout.mapArea, ShareCardColors.navy700)
        }

        if let hero = layout.hero { drawHero(hero, layout: layout) }
        if let badge = content.badge, let origin = layout.badgeOrigin { drawBadge(badge, origin: origin, sizes: sizes) }
        drawBrandRow(bottom: layout.mapArea.maxY - 16, mark: mark, mapMarkWidth: mapMarkWidth)

        // Footer: title, meta, then figures on its floor.
        let textWidth = 1080 - 2 * PostcardLayout.margin
        let titleFont = font(sizes.title, weight: 600)
        var baseline = layout.titleBaseline
        for (i, line) in wrap(content.title, titleFont, maxWidth: textWidth, maxLines: 2).enumerated() {
            if i > 0 { baseline += layout.titleLineHeight }
            text(line, x: PostcardLayout.margin, baseline: baseline, font: titleFont, color: ShareCardColors.text)
        }
        if let meta = postcardMetaLine(content, yourNote: yourNote) {
            let metaFont = font(sizes.meta, weight: 400)
            baseline += sizes.meta * 1.6
            text(ellipsize(meta, metaFont, maxWidth: textWidth), x: PostcardLayout.margin, baseline: baseline, font: metaFont, color: ShareCardColors.muted)
        }
        drawFigureColumns(layout.footerFigures, layout: layout, textWidth: textWidth)
    }

    private func drawFigureColumns(_ figures: [ShareCardFigure], layout: PostcardLayout, textWidth: CGFloat) {
        guard !figures.isEmpty else { return }
        // Hidden figures leave no gap: the ones present share the width equally (§11.0).
        let column = textWidth / CGFloat(figures.count)
        for (i, figure) in figures.enumerated() {
            let left = PostcardLayout.margin + CGFloat(i) * column
            let maxWidth = column - 24
            drawValue(figure.value, left: left, baseline: layout.figureValueBaseline, size: layout.sizes.value, maxWidth: maxWidth)
            let (label, labelFont) = shrinkThenEllipsize(figure.label, size: layout.sizes.label, floor: 22, maxWidth: maxWidth, weight: 500)
            text(label, x: left, baseline: layout.figureLabelBaseline, font: labelFont, color: ShareCardColors.muted)
        }
    }

    private func drawHero(_ hero: ShareCardFigure, layout: PostcardLayout) {
        let sizes = layout.sizes
        // Centred in the map area, clear of the story's top safe zone and the badge.
        let top: CGFloat = layout.story ? PostcardLayout.storySafe : 0
        let baseline = (top + layout.mapArea.maxY) / 2 + sizes.hero * 0.35
        let width = 1080 - 2 * PostcardLayout.margin
        drawValue(hero.value, left: 540, baseline: baseline, size: sizes.hero, maxWidth: width, align: .center)
        let (label, labelFont) = shrinkThenEllipsize(hero.label, size: sizes.label, floor: 22, maxWidth: width, weight: 500)
        text(label, x: 540, baseline: baseline + sizes.label * 1.8, font: labelFont, color: ShareCardColors.muted, align: .center)
    }
}
