import CoreGraphics
import Foundation

/// TASK-421 Slice 2e-2: the training receipt (SCOPE_1.9.6 §11.2) on iOS. The twin of Android's
/// `CardScope.drawReceipt`, with the same numbers, so a receipt looks the same from either phone.

nonisolated enum ReceiptSection: CaseIterable {
    case header, routeInset, badge, hero, figures, chart, splitsTable, brand
}

/// The receipt as drawn, with where each section landed in design units, so tests can check the stack.
nonisolated struct ReceiptPlan {
    let image: CGImage
    let sections: [ReceiptSection: CGRect]
}

/// Below this the chart gives up its place rather than draw bars that no longer read.
private let minChartHeight: CGFloat = 160

/// Which split rows fit the story table: at most `maxRows` entries, thinning to every 2nd, 5th or 10th
/// split for long activities (§11.2.6). Thinned rows are the round ones: km 5, 10, 15…
nonisolated func receiptTableRows(count: Int, maxRows: Int) -> [Int] {
    guard count > 0, maxRows > 0 else { return [] }
    if count <= maxRows { return Array(0..<count) }
    let step = [2, 5, 10, 20, 50].first { Int((Double(count) / Double($0)).rounded(.up)) <= maxRows }
        ?? Int((Double(count) / Double(maxRows)).rounded(.up))
    return Array(stride(from: step - 1, to: count, by: step).prefix(maxRows))
}

extension ShareCardRenderer {
    /// `conditionNote` is the localised "%@ (your note)" template, as for the postcard.
    static func renderReceipt(
        _ content: ShareCardContent,
        widthPx: Int? = nil,
        mark: CGImage? = nil,
        conditionNote: String
    ) -> ReceiptPlan? {
        precondition(content.composition == .receipt, "renderReceipt got \(content.composition)")
        var sections: [ReceiptSection: CGRect] = [:]
        let image = draw(content, widthPx: widthPx) { scope in
            sections = scope.drawReceipt(content, mark: mark) { note in
                String(format: conditionNote, locale: .current, note)
            }
        }
        return image.map { ReceiptPlan(image: $0, sections: sections) }
    }
}

extension CardDrawScope {
    /// A stack on navy/900, sections cut by 2 px dashed navy/700 rules: header (with a route-only inset
    /// when the route is on), badge, hero, up to 3 more figures, the splits or elevation chart, the
    /// story's splits table, and the brand row.
    func drawReceipt(_ content: ShareCardContent, mark: CGImage?, yourNote: (String) -> String) -> [ReceiptSection: CGRect] {
        let story = content.size == .story
        var sections: [ReceiptSection: CGRect] = [:]
        let margin = PostcardLayout.margin
        let right = 1080 - margin
        let gap: CGFloat = 16
        let top = story ? PostcardLayout.storySafe : margin
        // Content must end above the brand row, which sits on the bottom margin (square) or the safe zone (story).
        let floor = story ? 1920 - PostcardLayout.storySafe : 1080 - margin
        let brandTop = floor - Self.brandChipHeight
        let sizes = PostcardLayout.sizes(story: story)
        let heroSize: CGFloat = story ? 200 : 160
        fill(CGRect(x: 0, y: 0, width: 1080, height: story ? 1920 : 1080), ShareCardColors.navy900)

        // 1. Header, with the route inset top-right when the route is on.
        let insetSize: CGFloat = story ? 280 : 200
        var headerRight = right
        var headerBottom = top
        if let route = content.route {
            let inset = CGRect(x: right - insetSize, y: top, width: insetSize, height: insetSize)
            fill(inset, ShareCardColors.navy700, radius: 24)
            if let projection = RouteProjection.fit(route.runs.flatMap { $0 } + route.joins.flatMap { $0 }, in: rect(inset.insetBy(dx: 28, dy: 28))) {
                drawRoute(runs: route.runs.map(projection.project), joins: route.joins.map(projection.project), stroke: story ? 8 : 6)
            }
            sections[.routeInset] = inset
            headerRight = inset.minX - 24
            headerBottom = inset.maxY
        }
        let textWidth = headerRight - margin
        let titleFont = font(sizes.title, weight: 600)
        var baseline = top + sizes.title
        for (i, line) in wrap(content.title, titleFont, maxWidth: textWidth, maxLines: 2).enumerated() {
            if i > 0 { baseline += sizes.title * 1.2 }
            text(line, x: margin, baseline: baseline, font: titleFont, color: ShareCardColors.text)
        }
        if let meta = postcardMetaLine(content, yourNote: yourNote) {
            let metaFont = font(sizes.meta, weight: 400)
            // The meta line may run under the inset's width only below it.
            let metaWidth = baseline + sizes.meta * 1.6 > headerBottom ? right - margin : textWidth
            baseline += sizes.meta * 1.6
            text(ellipsize(meta, metaFont, maxWidth: metaWidth), x: margin, baseline: baseline, font: metaFont, color: ShareCardColors.muted)
        }
        headerBottom = max(headerBottom, baseline + 12)
        sections[.header] = CGRect(x: margin, y: top, width: right - margin, height: headerBottom - top)
        var y = headerBottom + gap
        dashedRule(y)
        y += gap

        // 2. Badge.
        if let badge = content.badge {
            drawBadge(badge, origin: CGPoint(x: margin, y: y), sizes: sizes)
            sections[.badge] = CGRect(x: margin, y: y, width: right - margin, height: sizes.badgeHeight)
            y += sizes.badgeHeight + gap
        }

        // 3. Hero, then 4. up to 3 more figures.
        let figures = Array(content.figures.prefix(4))
        if let hero = figures.first {
            let heroTop = y
            let heroBaseline = y + heroSize * 0.74
            drawValue(hero.value, left: margin, baseline: heroBaseline, size: heroSize, maxWidth: right - margin)
            let (label, labelFont) = shrinkThenEllipsize(hero.label, size: sizes.label, floor: 22, maxWidth: right - margin, weight: 500)
            text(label, x: margin, baseline: heroBaseline + sizes.label * 1.4, font: labelFont, color: ShareCardColors.muted)
            y = heroBaseline + sizes.label * 1.4 + 8
            sections[.hero] = CGRect(x: margin, y: heroTop, width: right - margin, height: y - heroTop)
        }
        let secondary = Array(figures.dropFirst())
        if !secondary.isEmpty {
            y += gap
            dashedRule(y)
            y += gap
            let figuresTop = y
            let column = (right - margin) / CGFloat(secondary.count)
            let valueBaseline = y + sizes.value * 0.74
            for (i, figure) in secondary.enumerated() {
                let left = margin + CGFloat(i) * column
                drawValue(figure.value, left: left, baseline: valueBaseline, size: sizes.value, maxWidth: column - 24)
                let (label, labelFont) = shrinkThenEllipsize(figure.label, size: sizes.label, floor: 22, maxWidth: column - 24, weight: 500)
                text(label, x: left, baseline: valueBaseline + sizes.label * 1.4, font: labelFont, color: ShareCardColors.muted)
            }
            y = valueBaseline + sizes.label * 1.4 + 8
            sections[.figures] = CGRect(x: margin, y: figuresTop, width: right - margin, height: y - figuresTop)
        }

        // 5. Chart: splits when usable, otherwise the elevation profile. §11.2 asks for 240 / 420 px; a badge
        // plus a two-line title can leave less on the square, so the chart gives up height before its place.
        let room = brandTop - gap - (y + 2 * gap)
        let chartHeight = min(story ? 420 : 240, room)
        let hasChart = !content.splits.isEmpty || content.elevation != nil
        if hasChart && chartHeight >= minChartHeight {
            y += gap
            dashedRule(y)
            y += gap
            let chart = CGRect(x: margin, y: y, width: right - margin, height: chartHeight)
            if !content.splits.isEmpty {
                splitsChart(content, area: chart)
            } else if let elevation = content.elevation {
                elevationChart(elevation.heights, area: chart)
            }
            sections[.chart] = chart
            y = chart.maxY
        }

        // 6. Story only: the splits table in whatever room is left above the brand row.
        if story && !content.splitRows.isEmpty {
            let rowHeight: CGFloat = 44
            // Four columns: "km 10 · 6:22" and "0.4 km · 2:31" must not ellipsize at 30 px.
            let columns = 4
            let tableTop = y + gap
            let rowsThatFit = max(0, Int((brandTop - gap - tableTop) / rowHeight))
            let indices = receiptTableRows(count: content.splitRows.count, maxRows: min(10, rowsThatFit * columns))
            if !indices.isEmpty {
                let columnWidth = (right - margin) / CGFloat(columns)
                let rowFont = font(sizes.label, weight: 500, tabular: true)
                let rows = (indices.count + columns - 1) / columns
                for (n, index) in indices.enumerated() {
                    let row = content.splitRows[index]
                    let x = margin + CGFloat(n % columns) * columnWidth
                    let rowBaseline = tableTop + CGFloat(n / columns) * rowHeight + sizes.label
                    text(ellipsize("\(row.label) · \(row.value)", rowFont, maxWidth: columnWidth - 12), x: x, baseline: rowBaseline,
                         font: rowFont, color: ShareCardColors.muted)
                }
                y = tableTop + CGFloat(rows) * rowHeight
                sections[.splitsTable] = CGRect(x: margin, y: tableTop, width: right - margin, height: y - tableTop)
            }
        }

        // 7. Brand row, left-aligned on the floor. No basemap, so no map mark beside it.
        drawBrandRow(bottom: floor, mark: mark, mapMarkWidth: 0, inset: margin)
        sections[.brand] = CGRect(x: margin, y: brandTop, width: right - margin, height: floor - brandTop)
        return sections
    }

    private func dashedRule(_ y: CGFloat) {
        context.saveGState()
        context.setStrokeColor(ShareCardColors.cg(ShareCardColors.navy700))
        context.setLineWidth(px(2))
        context.setLineDash(phase: 0, lengths: [px(12), px(8)])
        context.move(to: CGPoint(x: px(PostcardLayout.margin), y: px(y)))
        context.addLine(to: CGPoint(x: px(1080 - PostcardLayout.margin), y: px(y)))
        context.strokePath()
        context.restoreGState()
    }

    /// Taller is faster. The fastest full split is gold only when the card's badge is the fastest 1 km.
    private func splitsChart(_ content: ShareCardContent, area: CGRect) {
        let bars = content.splits
        let goldFastest = content.badge?.key == AchievementType.fastest1K.rawValue
        let labelRoom = PostcardLayout.sizes(story: content.size == .story).label + 8
        let plotTop = area.minY + labelRoom
        let slot = area.width / CGFloat(bars.count)
        let barGap = min(8, slot * 0.2)
        for (i, bar) in bars.enumerated() {
            let left = area.minX + CGFloat(i) * slot + barGap / 2
            let fraction = CGFloat(min(max(bar.heightFraction, 0), 1))
            let barTop = area.maxY - (area.maxY - plotTop) * fraction
            let color = bar.isFastest && goldFastest && !bar.isPartial ? ShareCardColors.gold : ShareCardColors.cyan
            let cg = ShareCardColors.cg(color)
            context.setFillColor(bar.isPartial ? cg.copy(alpha: 128.0 / 255) ?? cg : cg)
            let box = rect(CGRect(x: left, y: barTop, width: slot - barGap, height: area.maxY - barTop))
            let r = min(px(min(6, (slot - barGap) / 2)), box.width / 2, box.height / 2)
            context.addPath(CGPath(roundedRect: box, cornerWidth: r, cornerHeight: r, transform: nil))
            context.fillPath()
            if bar.isPartial, content.splitRows.indices.contains(i) {
                // Usually the last bar, so the label hangs left from the bar's right edge, never off the card.
                text(content.splitRows[i].label, x: left + slot - barGap, baseline: barTop - 8, font: font(22, weight: 500),
                     color: ShareCardColors.muted, align: .right)
            }
        }
    }

    /// The elevation profile as a cyan area at 40%.
    private func elevationChart(_ heights: [Float], area: CGRect) {
        guard heights.count >= 2 else { return }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: px(area.minX), y: px(area.maxY)))
        for (i, h) in heights.enumerated() {
            let x = area.minX + area.width * CGFloat(i) / CGFloat(heights.count - 1)
            path.addLine(to: CGPoint(x: px(x), y: px(area.maxY - area.height * CGFloat(min(max(h, 0), 1)))))
        }
        path.addLine(to: CGPoint(x: px(area.maxX), y: px(area.maxY)))
        path.closeSubpath()
        let cyan = ShareCardColors.cg(ShareCardColors.cyan)
        context.setFillColor(cyan.copy(alpha: 102.0 / 255) ?? cyan)
        context.addPath(path)
        context.fillPath()
    }
}
