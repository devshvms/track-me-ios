import CoreGraphics
import UIKit

/// A map snapshot taken at one camera keyframe, with every route that shows in it already
/// projected into the snapshot's pixels by MapKit's own snapshot projection, so a pitched camera
/// needs no maths here. Routes and image may arrive late (both providers may block until the
/// snapshot exists); width and height are the snapshot's size, known up front.
final class RecapKeyframe {
    let width: CGFloat
    let height: CGFloat
    private let routesProvider: () -> [Int: [CGPoint]]
    let image: () -> UIImage?
    private(set) lazy var routes: [Int: [CGPoint]] = routesProvider()

    init(width: CGFloat, height: CGFloat, routes: @escaping () -> [Int: [CGPoint]], image: @escaping () -> UIImage?) {
        self.width = width
        self.height = height
        self.routesProvider = routes
        self.image = image
    }

    convenience init(image: UIImage, routes: [Int: [CGPoint]]) {
        self.init(width: image.size.width * image.scale, height: image.size.height * image.scale, routes: { routes }, image: { image })
    }

    /// A 1080×1920 snapshot is 8 MB decoded and ~0.4 MB as JPEG.
    static func compressed(_ image: UIImage, routes: [Int: [CGPoint]], quality: CGFloat = 0.9) -> RecapKeyframe {
        let data = image.jpegData(compressionQuality: quality) ?? Data()
        return RecapKeyframe(width: image.size.width * image.scale, height: image.size.height * image.scale,
                             routes: { routes }, image: { UIImage(data: data) })
    }
}

struct RecapKeyframes {
    let wide: RecapKeyframe
    let perTrip: [Int: RecapKeyframe]
    let overviews: [Int: RecapKeyframe]
    let final: RecapKeyframe
}

struct RecapTrip {
    let km: Double
    let persona: RidePersona
    let destination: String
    let hudLine: String
    /// Segments of the trip's points that cross a recording gap (`RecapRoute.flattened`): index
    /// `i` is the segment from point `i` to `i + 1`, drawn as a thin dashed straight line.
    var gapSegments: Set<Int> = []
    /// The country label at the bottom (§13: flag and name, switching when a route crosses), in
    /// the app's language from `RecapPlaceResolver`. Empty draws nothing.
    var countryFlag: String = ""
    var countryName: String = ""
    /// Walks, runs and short rides draw as a card at their city instead of a route over the map
    /// (§13). `cardShape` is `RecapRoute.cardShape` (unit box); its gaps are `gapSegments`.
    var isRouteCard = false
    var cardShape: [CGPoint]?
}

/// The preview's switches (§13: hide place names, hide the country label). The export uses the
/// same options, so the file matches what the rider saw. Same as Android's.
struct RecapComposerOptions: Equatable {
    var showPlaceNames = true
    var showCountryLabel = true
}

struct RecapText {
    let period: String
    let hookLines: [String]
    let kmUnit: String
    let outroLines: [String]
    let attribution: String
    var watermark: String = "TrackMe"
}

/// Draws frame by frame what the recap prototype draws (SCOPE_1.9.8 §13), matching Android's
/// `RecapFrameComposer`: cross-zoomed map snapshots, the route drawing behind the persona with a
/// km counter, the destination pill, overviews and the end card.
final class RecapFrameComposer {
    static let maxDecoded = 3

    private let plan: RecapTimeline.Plan
    private let trips: [RecapTrip]
    private let keyframes: RecapKeyframes
    private let text: RecapText
    private let options: RecapComposerOptions
    private var decoded: [(RecapKeyframe, UIImage)] = []
    private var cumulative: [ObjectIdentifier: [Int: [CGFloat]]] = [:]
    private let totalKm: Double

    init(plan: RecapTimeline.Plan, trips: [RecapTrip], keyframes: RecapKeyframes, text: RecapText,
         options: RecapComposerOptions = RecapComposerOptions()) {
        self.plan = plan
        self.trips = trips
        self.keyframes = keyframes
        self.text = text
        self.options = options
        totalKm = plan.trips.reduce(0) { $0 + trips[$1.tripIndex].km } + plan.countedOnly.reduce(0) { $0 + (trips.indices.contains($1) ? trips[$1].km : 0) }
    }

    /// `context` is the encoder's bottom-up bitmap context; drawing happens top-down inside.
    func draw(context: CGContext, width w: CGFloat, height h: CGFloat, t: Double) {
        // UIKit text and image drawing autoreleases per call; without a pool per frame a 50 s
        // export holds every frame's temporaries until it ends.
        autoreleasepool { drawFrame(context: context, width: w, height: h, t: t) }
    }

    private func drawFrame(context: CGContext, width w: CGFloat, height h: CGFloat, t: Double) {
        context.saveGState()
        context.translateBy(x: 0, y: h)
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext(); context.restoreGState() }

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if t < RecapTimeline.introSeconds {
            drawIntro(context, t, w, h)
        } else if t >= plan.outroStart {
            drawOutro(context, t, w, h)
        } else {
            drawBody(context, t, w, h)
        }
        drawChrome(context, t, w, h)
    }

    // MARK: Shots

    private func drawIntro(_ c: CGContext, _ t: Double, _ w: CGFloat, _ h: CGFloat) {
        let p = CGFloat(t / RecapTimeline.introSeconds)
        drawKeyframe(c, keyframes.wide, zoom: 1 + 0.5 * p, alpha: 1, w, h)
        if let first = plan.trips.first?.tripIndex, let kf = keyframes.perTrip[first], p > 0.6 {
            drawKeyframe(c, kf, zoom: 1.15 - 0.15 * p, alpha: (p - 0.6) / 0.4, w, h)
        }
        for (i, line) in text.hookLines.enumerated() where p > CGFloat(i) * 0.25 {
            drawBubble(line, centerX: w / 2, baselineY: h * (0.42 + CGFloat(i) * 0.07), size: w * 0.042, accent: i == 1)
        }
    }

    private func drawBody(_ c: CGContext, _ t: Double, _ w: CGFloat, _ h: CGFloat) {
        guard !plan.trips.isEmpty else { return }
        if let o = plan.overviews.first(where: { t >= $0.start && t < $0.end }) {
            let kf = keyframes.overviews[o.afterTripIndex] ?? keyframes.final
            let p = CGFloat((t - o.start) / (o.end - o.start))
            if let prev = keyframes.perTrip[o.afterTripIndex], p < 0.3 { drawKeyframe(c, prev, zoom: 1, alpha: 1, w, h) }
            let zoom = 1.04 - 0.04 * p
            drawKeyframe(c, kf, zoom: zoom, alpha: min(1, p / 0.3), w, h)
            drawRoutes(c, kf, upTo: o.afterTripIndex, w, h, zoom: zoom)
            return
        }
        let shotIndex = max(0, plan.trips.lastIndex(where: { t >= $0.flyStart }) ?? 0)
        let shot = plan.trips[shotIndex]
        let kf = keyframes.perTrip[shot.tripIndex] ?? keyframes.wide
        if t < shot.drawStart {
            let p = CGFloat((t - shot.flyStart) / (shot.drawStart - shot.flyStart))
            drawKeyframe(c, previousFrame(shotIndex), zoom: 1 + 0.35 * p, alpha: 1, w, h)
            drawKeyframe(c, kf, zoom: 1.15 - 0.15 * p, alpha: p, w, h)
        } else if t < shot.drawEnd {
            let f = CGFloat((t - shot.drawStart) / (shot.drawEnd - shot.drawStart))
            drawKeyframe(c, kf, zoom: 1, alpha: 1, w, h)
            if drawsAsCard(shot.tripIndex, kf) {
                drawRouteCard(c, trips[shot.tripIndex], fraction: f, w, h)
            } else {
                drawRoute(c, kf, trip: shot.tripIndex, fraction: f, w, h, zoom: 1, head: true)
            }
        } else {
            let p = CGFloat((t - shot.drawEnd) / (shot.holdEnd - shot.drawEnd))
            let zoom = 1 + 0.05 * p
            drawKeyframe(c, kf, zoom: zoom, alpha: 1, w, h)
            if drawsAsCard(shot.tripIndex, kf) {
                drawRouteCard(c, trips[shot.tripIndex], fraction: 1, w, h)
            } else {
                drawRoute(c, kf, trip: shot.tripIndex, fraction: 1, w, h, zoom: zoom, head: false)
                if let pill = destinationPill(at: t), let end = routeEnd(kf, trip: shot.tripIndex, w, h, zoom: zoom) {
                    drawBubble(pill, centerX: end.x, baselineY: end.y - w * 0.07, size: w * 0.034, accent: false)
                }
            }
        }
    }

    private func drawOutro(_ c: CGContext, _ t: Double, _ w: CGFloat, _ h: CGFloat) {
        let p = CGFloat((t - plan.outroStart) / RecapTimeline.outroSeconds)
        let zoom = 1.06 - 0.06 * p
        drawKeyframe(c, keyframes.final, zoom: zoom, alpha: 1, w, h)
        drawRoutes(c, keyframes.final, upTo: Int.max, w, h, zoom: zoom)
        let a = min(1, p / 0.3)
        let card = CGRect(x: w * 0.08, y: h * 0.62, width: w * 0.84, height: h * 0.28)
        c.setFillColor(UIColor(red: 8 / 255, green: 14 / 255, blue: 22 / 255, alpha: 0.67 * a).cgColor)
        c.addPath(UIBezierPath(roundedRect: card, cornerRadius: w * 0.04).cgPath)
        c.fillPath()
        drawText(String(format: "%@ %@", formatKm(totalKm), text.kmUnit), center: CGPoint(x: w / 2, y: h * 0.71), size: w * 0.09, bold: true, alpha: a)
        for (i, line) in text.outroLines.enumerated() {
            drawText(line, center: CGPoint(x: w / 2, y: h * (0.77 + CGFloat(i) * 0.04)), size: w * 0.036, bold: true, alpha: a)
        }
    }

    private func drawChrome(_ c: CGContext, _ t: Double, _ w: CGFloat, _ h: CGFloat) {
        let m = w * 0.05
        let colors = [UIColor.black.withAlphaComponent(0.59).cgColor, UIColor.clear.cgColor, UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.35).cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.16, 0.93, 1]) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: h), options: [])
        }
        drawText(text.period, origin: CGPoint(x: m, y: m), size: w * 0.03, bold: true)
        drawText(String(format: "%@ %@", formatKm(kmSoFar(t)), text.kmUnit), origin: CGPoint(x: m, y: m + w * 0.04), size: w * 0.05, bold: true)
        if let trip = currentTrip(t) {
            drawText(trips[trip].hudLine, origin: CGPoint(x: m, y: m + w * 0.105), size: w * 0.028, bold: false)
        }
        drawText(text.watermark, origin: CGPoint(x: w - m, y: m), size: w * 0.03, bold: true, alignRight: true)
        if let label = countryLabel(at: t) {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: 2), blur: w * 0.01, color: UIColor.black.withAlphaComponent(0.7).cgColor)
            drawText(label, center: CGPoint(x: w / 2, y: h * 0.80), size: w * 0.044, bold: true, alpha: 1)
            c.restoreGState()
        }
        drawText(text.attribution, origin: CGPoint(x: m, y: h - m - w * 0.03), size: w * 0.022, bold: false)
    }

    // MARK: Helpers

    /// The destination pill during a trip's hold, or nil: hidden with place names off or when the
    /// trip has no destination text.
    func destinationPill(at t: Double) -> String? {
        guard options.showPlaceNames, t < plan.outroStart,
              !plan.overviews.contains(where: { t >= $0.start && t < $0.end }),
              let shot = plan.trips.last(where: { t >= $0.flyStart }), t >= shot.drawEnd else { return nil }
        guard !trips[shot.tripIndex].isRouteCard else { return nil }   // the card's title carries the place
        let pill = trips[shot.tripIndex].destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return pill.isEmpty ? nil : pill
    }

    /// The country label for the trip on screen (flag and name), or nil: hidden with the switch
    /// off, during the hook and the end card, or when the trip's country isn't known.
    func countryLabel(at t: Double) -> String? {
        guard options.showCountryLabel, t >= RecapTimeline.introSeconds * 0.85, t < plan.outroStart,
              let index = currentTrip(t) else { return nil }
        let label = [trips[index].countryFlag, trips[index].countryName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return label.isEmpty ? nil : label
    }

    private func previousFrame(_ shotIndex: Int) -> RecapKeyframe {
        guard shotIndex > 0 else { return keyframes.wide }
        let prev = plan.trips[shotIndex - 1].tripIndex
        if plan.overviews.contains(where: { $0.afterTripIndex == prev }), let o = keyframes.overviews[prev] { return o }
        return keyframes.perTrip[prev] ?? keyframes.wide
    }

    private func currentTrip(_ t: Double) -> Int? {
        plan.trips.last(where: { t >= $0.flyStart && t < plan.outroStart })?.tripIndex
    }

    private func kmSoFar(_ t: Double) -> Double {
        if t >= plan.outroStart { return totalKm }
        return plan.trips.reduce(0) { km, shot in
            let tripKm = trips[shot.tripIndex].km
            if t >= shot.drawEnd { return km + tripKm }
            if t > shot.drawStart { return km + tripKm * (t - shot.drawStart) / (shot.drawEnd - shot.drawStart) }
            return km
        }
    }

    private let kmFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f
    }()

    private func formatKm(_ km: Double) -> String {
        kmFormatter.string(from: NSNumber(value: km.rounded())) ?? String(Int(km))
    }

    /// Maps snapshot pixels to frame points, covering the frame (never letterboxed when zoom ≥ 1).
    private func cover(_ kf: RecapKeyframe, zoom: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGAffineTransform {
        let s = max(w / kf.width, h / kf.height) * zoom
        return CGAffineTransform(translationX: w / 2, y: h / 2).scaledBy(x: s, y: s).translatedBy(x: -kf.width / 2, y: -kf.height / 2)
    }

    private func image(for kf: RecapKeyframe) -> UIImage? {
        if let i = decoded.firstIndex(where: { $0.0 === kf }) {
            let hit = decoded.remove(at: i)
            decoded.append(hit)
            return hit.1
        }
        guard let img = kf.image() else { return nil }
        decoded.append((kf, img))
        if decoded.count > Self.maxDecoded { decoded.removeFirst() }
        return img
    }

    private func drawKeyframe(_ c: CGContext, _ kf: RecapKeyframe, zoom: CGFloat, alpha: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        guard alpha > 0, let img = image(for: kf) else { return }
        let rect = CGRect(x: 0, y: 0, width: kf.width, height: kf.height).applying(cover(kf, zoom: zoom, w, h))
        img.draw(in: rect, blendMode: .normal, alpha: min(1, max(0, alpha)))
    }

    private func drawRoutes(_ c: CGContext, _ kf: RecapKeyframe, upTo: Int, _ w: CGFloat, _ h: CGFloat, zoom: CGFloat) {
        for shot in plan.trips where shot.tripIndex <= upTo {
            drawRoute(c, kf, trip: shot.tripIndex, fraction: 1, w, h, zoom: zoom, head: false)
        }
    }

    static func cumulativeLengths(_ pts: [CGPoint]) -> [CGFloat] {
        var out = [CGFloat](repeating: 0, count: pts.count)
        for i in pts.indices.dropFirst() { out[i] = out[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        return out
    }

    private func drawRoute(_ c: CGContext, _ kf: RecapKeyframe, trip: Int, fraction: CGFloat, _ w: CGFloat, _ h: CGFloat, zoom: CGFloat, head: Bool) {
        guard let pts = kf.routes[trip], pts.count >= 2 else { return }
        let key = ObjectIdentifier(kf)
        let cum = cumulative[key]?[trip] ?? {
            let v = Self.cumulativeLengths(pts)
            cumulative[key, default: [:]][trip] = v
            return v
        }()
        let target = (cum.last ?? 0) * min(1, max(0, fraction))
        let paths = Self.routePaths(pts, gapSegments: trips[trip].gapSegments, cumulative: cum, upTo: target,
                                    transform: cover(kf, zoom: zoom, w, h))
        let headPoint = paths.head
        let color = personaColor(trips[trip].persona).cgColor
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.addPath(paths.solid); c.setStrokeColor(UIColor.white.withAlphaComponent(0.43).cgColor); c.setLineWidth(w * 0.018); c.strokePath()
        c.addPath(paths.solid); c.setStrokeColor(color); c.setLineWidth(w * 0.009); c.strokePath()
        if !paths.dashed.isEmpty {
            // §13: a gap in a recording is a thin dashed straight line.
            c.saveGState()
            c.setLineCap(.butt)
            c.setLineDash(phase: 0, lengths: [w * 0.014, w * 0.010])
            c.addPath(paths.dashed); c.setStrokeColor(UIColor.white.withAlphaComponent(0.6).cgColor); c.setLineWidth(w * 0.007); c.strokePath()
            c.addPath(paths.dashed); c.setStrokeColor(color); c.setLineWidth(w * 0.0035); c.strokePath()
            c.restoreGState()
        }
        if head {
            c.setFillColor(UIColor.white.cgColor)
            c.fillEllipse(in: CGRect(x: headPoint.x - w * 0.026, y: headPoint.y - w * 0.026, width: w * 0.052, height: w * 0.052))
            c.setFillColor(personaColor(trips[trip].persona).cgColor)
            c.fillEllipse(in: CGRect(x: headPoint.x - w * 0.02, y: headPoint.y - w * 0.02, width: w * 0.04, height: w * 0.04))
            drawText(String(format: "+%.1f %@", trips[trip].km * Double(fraction), text.kmUnit),
                     origin: CGPoint(x: headPoint.x + w * 0.04, y: headPoint.y - w * 0.06), size: w * 0.03, bold: true)
        }
    }

    /// The route drawn up to `target` (a length along the whole line, gaps included): recorded
    /// runs in `solid`, the straight segments across gaps in `dashed`, and where the head is.
    /// The head travels the gaps too, so the draw keeps an even pace.
    static func routePaths(_ pts: [CGPoint], gapSegments: Set<Int>, cumulative cum: [CGFloat], upTo target: CGFloat,
                           transform m: CGAffineTransform) -> (solid: CGPath, dashed: CGPath, head: CGPoint) {
        let solid = CGMutablePath()
        let dashed = CGMutablePath()
        var head = CGPoint.zero
        var previous = CGPoint.zero
        for i in pts.indices {
            var p = pts[i]
            let past = i > 0 && cum[i] > target
            if past {
                let seg = cum[i] - cum[i - 1]
                let k = seg > 0 ? (target - cum[i - 1]) / seg : 0
                p = CGPoint(x: pts[i - 1].x + (p.x - pts[i - 1].x) * k, y: pts[i - 1].y + (p.y - pts[i - 1].y) * k)
            }
            let q = p.applying(m)
            if i == 0 {
                solid.move(to: q)
            } else if gapSegments.contains(i - 1) {
                dashed.move(to: previous)
                dashed.addLine(to: q)
                solid.move(to: q)
            } else {
                solid.addLine(to: q)
            }
            previous = q
            head = q
            if past { break }
        }
        return (solid, dashed, head)
    }

    /// A card when the trip is one (§13), or when its map route can't be drawn in this shot.
    private func drawsAsCard(_ trip: Int, _ kf: RecapKeyframe) -> Bool {
        trips[trip].isRouteCard || (kf.routes[trip]?.count ?? 0) < 2
    }

    /// The card's title: the place (flag and city), or the trip's date and type with place names
    /// off or no place known.
    func routeCardTitle(_ trip: RecapTrip) -> String {
        let place = trip.destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return options.showPlaceNames && !place.isEmpty ? place : trip.hudLine
    }

    /// A route card at the trip's city, as on Android: the place, the route shape drawn up to
    /// `fraction` with gaps dashed, and the km counter. Without a shape (all of it trimmed for
    /// privacy) it's a short card with just the title and km.
    private func drawRouteCard(_ c: CGContext, _ trip: RecapTrip, fraction: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let shape = trip.cardShape ?? []
        let hasShape = shape.count >= 2
        let cardW = w * 0.44
        let cardH = hasShape ? w * 0.46 : w * 0.22
        let card = CGRect(x: (w - cardW) / 2, y: hasShape ? h * 0.34 : h * 0.41, width: cardW, height: cardH)
        c.setFillColor(UIColor(red: 16 / 255, green: 20 / 255, blue: 27 / 255, alpha: 228 / 255).cgColor)
        c.addPath(UIBezierPath(roundedRect: card, cornerRadius: w * 0.035).cgPath)
        c.fillPath()
        let pad = w * 0.03
        drawText(routeCardTitle(trip), origin: CGPoint(x: card.minX + pad, y: card.minY + pad), size: w * 0.028, bold: true)
        if hasShape {
            let box = CGRect(x: card.minX + pad, y: card.minY + w * 0.08, width: cardW - 2 * pad, height: cardH - w * 0.19)
            let m = CGAffineTransform(a: box.width, b: 0, c: 0, d: box.height, tx: box.minX, ty: box.minY)
            let placed = shape.map { $0.applying(m) }
            let cum = Self.cumulativeLengths(placed)
            let paths = Self.routePaths(placed, gapSegments: trip.gapSegments, cumulative: cum,
                                        upTo: (cum.last ?? 0) * min(1, max(0, fraction)), transform: .identity)
            let color = personaColor(trip.persona).cgColor
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.addPath(paths.solid); c.setStrokeColor(UIColor.white.withAlphaComponent(0.43).cgColor); c.setLineWidth(w * 0.015); c.strokePath()
            c.addPath(paths.solid); c.setStrokeColor(color); c.setLineWidth(w * 0.008); c.strokePath()
            if !paths.dashed.isEmpty {
                c.saveGState()
                c.setLineCap(.butt)
                c.setLineDash(phase: 0, lengths: [w * 0.012, w * 0.009])
                c.addPath(paths.dashed); c.setStrokeColor(color); c.setLineWidth(w * 0.0035); c.strokePath()
                c.restoreGState()
            }
        }
        drawText(String(format: "+%.1f %@", trip.km * Double(min(1, max(0, fraction))), text.kmUnit),
                 origin: CGPoint(x: card.minX + pad, y: card.maxY - pad - w * 0.05), size: w * 0.042, bold: true)
    }

    private func routeEnd(_ kf: RecapKeyframe, trip: Int, _ w: CGFloat, _ h: CGFloat, zoom: CGFloat) -> CGPoint? {
        guard let last = kf.routes[trip]?.last else { return nil }
        return last.applying(cover(kf, zoom: zoom, w, h))
    }

    private func font(_ size: CGFloat, bold: Bool) -> UIFont { bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size) }

    private func drawText(_ s: String, origin: CGPoint, size: CGFloat, bold: Bool, alignRight: Bool = false, alpha: CGFloat = 1) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, bold: bold), .foregroundColor: UIColor.white.withAlphaComponent(alpha)]
        let str = s as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: CGPoint(x: alignRight ? origin.x - sz.width : origin.x, y: origin.y), withAttributes: attrs)
    }

    private func drawText(_ s: String, center: CGPoint, size: CGFloat, bold: Bool, alpha: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, bold: bold), .foregroundColor: UIColor.white.withAlphaComponent(alpha)]
        let str = s as NSString
        let sz = str.size(withAttributes: attrs)
        str.draw(at: CGPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2), withAttributes: attrs)
    }

    private func drawBubble(_ label: String, centerX: CGFloat, baselineY: CGFloat, size: CGFloat, accent: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font(size, bold: true), .foregroundColor: UIColor(red: 20 / 255, green: 24 / 255, blue: 30 / 255, alpha: 1)]
        let str = label as NSString
        let sz = str.size(withAttributes: attrs)
        let pad = size * 0.6
        let rect = CGRect(x: centerX - sz.width / 2 - pad, y: baselineY - sz.height - pad * 0.3, width: sz.width + 2 * pad, height: sz.height + pad * 0.9)
        (accent ? UIColor(red: 1, green: 205 / 255, blue: 64 / 255, alpha: 1) : UIColor.white.withAlphaComponent(0.88)).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
        str.draw(at: CGPoint(x: centerX - sz.width / 2, y: baselineY - sz.height), withAttributes: attrs)
    }

    private func personaColor(_ persona: RidePersona) -> UIColor {
        switch persona {
        case .walk: return UIColor(red: 102 / 255, green: 214 / 255, blue: 132 / 255, alpha: 1)
        case .run: return UIColor(red: 77 / 255, green: 182 / 255, blue: 1, alpha: 1)
        case .cycling: return UIColor(red: 1, green: 176 / 255, blue: 46 / 255, alpha: 1)
        case .bikeDrive: return UIColor(red: 164 / 255, green: 120 / 255, blue: 1, alpha: 1)
        default: return UIColor(red: 1, green: 92 / 255, blue: 138 / 255, alpha: 1)
        }
    }
}
