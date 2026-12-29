import MapKit
import SwiftUI

private let autoPauseStripColor = Color(red: 100.0 / 255.0, green: 116.0 / 255.0, blue: 139.0 / 255.0)
private let manualPauseColor = Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0)
private let unknownPauseColor = Color(red: 148.0 / 255.0, green: 163.0 / 255.0, blue: 184.0 / 255.0)
private let inspectionLiveCyan = Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0)

func pauseIntervalLabel(for kind: RidePauseKind) -> String {
    switch kind {
    case .auto: return LocalizationHelper.localized("Auto-pause")
    case .manual: return LocalizationHelper.localized("Manual stop")
    case .unknown: return LocalizationHelper.localized("Pause")
    case .none: return ""
    }
}

struct RideChartControlsBar: View {
    let viewport: RideChartViewport
    let showAutoPauses: Bool
    let hasAutoPauses: Bool
    let onToggleAutoPauses: () -> Void
    let onReset: () -> Void
    /// The inline chart offers "Full ride" here once zoomed; the split view has its own.
    let showFullRide: Bool

    var body: some View {
        HStack(spacing: 6) {
            if hasAutoPauses {
                Button(action: onToggleAutoPauses) {
                    Label(
                        LocalizationHelper.localized("Show auto-pauses"),
                        systemImage: showAutoPauses ? "checkmark.circle.fill" : "circle"
                    )
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(showAutoPauses ? BrandColor.primary.opacity(0.18) : Color(UIColor.secondarySystemBackground))
                    .foregroundStyle(showAutoPauses ? BrandColor.primary : .secondary)
                    .clipShape(Capsule())
                }
                .accessibilityLabel(LocalizationHelper.localized("Show auto-pauses"))
                .accessibilityValue(showAutoPauses ? LocalizationHelper.localized("On") : LocalizationHelper.localized("Off"))
            }

            Spacer(minLength: 4)

            if showFullRide && viewport.isZoomed {
                Button(LocalizationHelper.localized("Full ride"), action: onReset)
                    .font(.caption.weight(.semibold))
            }
        }
    }
}

struct RideInspectorSummaryRow: View {
    let readModel: RideChartReadModel
    let scrubIndex: Int
    let distanceText: String
    let isLiveWindow: Bool
    let showAutoPauses: Bool
    var onFocusPause: ((RideChartPauseInterval) -> Void)? = nil

    var body: some View {
        let clamped = min(max(scrubIndex, 0), max(0, readModel.samples.count - 1))
        let elapsedMs = readModel.elapsedMillis(forRawIndex: clamped)
        let movingMs = readModel.movingMillis(forRawIndex: clamped)
        let pause = readModel.pauseInterval(containing: clamped).flatMap {
            ($0.kind != .auto || showAutoPauses) ? $0 : nil
        }

        VStack(spacing: 4) {
            Text(
                "\(LocalizationHelper.localized("Elapsed")): \(formatInspectionDuration(elapsedMs))  ·  \(LocalizationHelper.localized("Moving time")): \(formatInspectionDuration(movingMs))  ·  \(distanceText)"
            )
            .font(.caption.weight(.semibold))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)

            if pause != nil || isLiveWindow {
                HStack(spacing: 8) {
                    if let pause {
                        let color: Color = switch pause.kind {
                        case .manual: manualPauseColor
                        case .auto: autoPauseStripColor
                        case .unknown: unknownPauseColor
                        case .none: autoPauseStripColor
                        }
                        let text = pause.elapsedDurationMillis > 0
                            ? "\(pauseIntervalLabel(for: pause.kind)) · \(formatInspectionDuration(pause.elapsedDurationMillis))"
                            : pauseIntervalLabel(for: pause.kind)
                        let pill = Text(text)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(color.opacity(0.18), in: Capsule())
                            .foregroundStyle(color)
                        if let onFocusPause {
                            Button { onFocusPause(pause) } label: { pill }
                                .buttonStyle(.plain)
                        } else {
                            pill
                        }
                    }
                    if isLiveWindow {
                        Label(LocalizationHelper.localized("Live Share"), systemImage: "antenna.radiowaves.left.and.right")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(inspectionLiveCyan.opacity(0.18), in: Capsule())
                            .foregroundStyle(inspectionLiveCyan)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Plot-width-bounded inspection chart backed by `RideChartReadModel`.
struct RideBoundedInspectionChart: View {
    let points: [GPSPoint]
    let readModel: RideChartReadModel
    @Binding var viewport: RideChartViewport
    let showAutoPauses: Bool
    let scrubIndex: Int
    let onScrub: (Int) -> Void
    let liveShareIntervals: [LiveShareInterval]
    var chartHeight: CGFloat = 190
    var onScrubFinished: () -> Void = {}
    var onFullRide: (() -> Void)?
    /// Inline only: an expand icon at the right end of the legend row, replacing the standalone
    /// expand row that sat between the map and the chart (SCOPE_1.9.6 §4 "Ride Details polish" 1).
    var onExpand: (() -> Void)? = nil
    /// TASK-443: the chart's spoken summary, when the caller already has it. Building it walks and
    /// sorts every point, which on an 8 h ride cost ~0.2 s on every redraw.
    var accessibilityDescription: String? = nil

    @ObservedObject private var unitSettings = UnitSettings.shared
    @State private var pinchStartViewport: RideChartViewport? = nil
    @State private var panStartViewport: RideChartViewport? = nil
    @State private var lastTapTime: Date = .distantPast
    @State private var lastTapX: CGFloat = -.infinity

    var body: some View {
        let domain = readModel.domain(for: viewport)
        let domainLo = domain.low
        let domainHi = domain.high
        let domainSpan = max(1.0, domainHi - domainLo)
        let visiblePauses = readModel.visiblePauseIntervals(showAutoPauses: showAutoPauses)

        let minSpeed = readModel.minSpeedKmh
        let maxSpeed = readModel.maxSpeedKmh
        let speedRange = readModel.speedRangeKmh
        let minAlt = readModel.minAltitude
        let maxAlt = readModel.maxAltitude
        let altRange = readModel.altitudeRange
        let showAltitude = readModel.hasAltitudeData

        let startMoving = readModel.movingMillis(forRawIndex: readModel.nearestRawIndex(forVisualX: domainLo))
        let endMoving = readModel.movingMillis(forRawIndex: readModel.nearestRawIndex(forVisualX: domainHi))

        let activePause = readModel.pauseInterval(containing: scrubIndex).flatMap {
            ($0.kind != .auto || showAutoPauses) ? $0 : nil
        }

        VStack(spacing: 4) {
            HStack(spacing: 14) {
                HStack(spacing: 5) {
                    Circle().fill(BrandColor.chartSpeed).frame(width: 8, height: 8)
                    Text(LocalizationHelper.localized("Speed"))
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                if showAltitude {
                    HStack(spacing: 5) {
                        Circle().fill(BrandColor.chartAltitude).frame(width: 8, height: 8)
                        Text(CombinedMetricLineChart.altitudeSeriesName)
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                if let onExpand {
                    // Drawn at caption size so the legend row keeps its height; the padding trick
                    // widens only the hit area, to about 44 pt.
                    Button(action: onExpand) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                            .padding(14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(-14)
                    .accessibilityLabel(LocalizationHelper.localized("Expand chart"))
                }
            }
            .padding(.horizontal, 4)

            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let height = max(1, geometry.size.height)
                let topPad: CGFloat = 24
                let bottomPad: CGFloat = 20
                let usableH = max(1, height - topPad - bottomPad)
                let buckets = readModel.buildBuckets(
                    viewport: viewport,
                    plotWidthPx: Int(width)
                )

                Canvas { ctx, size in
                    // Live Share intervals
                    if !liveShareIntervals.isEmpty, let first = readModel.samples.first, let last = readModel.samples.last {
                        for interval in liveShareIntervals {
                            let sMs = Int64((interval.startDate.timeIntervalSince1970 * 1_000.0).rounded())
                            let eMs = Int64((interval.endDate.timeIntervalSince1970 * 1_000.0).rounded())
                            guard eMs > first.timestampMillis, sMs < last.timestampMillis else { continue }
                            let vStart = readModel.visualX(forTimestamp: max(first.timestampMillis, sMs))
                            let vEnd = readModel.visualX(forTimestamp: min(last.timestampMillis, eMs))
                            guard vEnd >= domainLo, vStart <= domainHi else { continue }
                            let x1 = CGFloat(min(max((vStart - domainLo) / domainSpan, 0), 1)) * size.width
                            let x2 = CGFloat(min(max((vEnd - domainLo) / domainSpan, 0), 1)) * size.width
                            let rect = CGRect(x: x1, y: 0, width: max(3, x2 - x1), height: size.height)
                            ctx.fill(Path(rect), with: .color(inspectionLiveCyan.opacity(0.16)))
                        }
                    }

                    // GPS signal gaps
                    for gap in readModel.gapIntervals where gap.endVisualX >= domainLo && gap.startVisualX <= domainHi {
                        let x1 = CGFloat(min(max((gap.startVisualX - domainLo) / domainSpan, 0), 1)) * size.width
                        let x2 = CGFloat(min(max((gap.endVisualX - domainLo) / domainSpan, 0), 1)) * size.width
                        let rect = CGRect(x: x1, y: 0, width: max(2, x2 - x1), height: size.height)
                        ctx.fill(Path(rect), with: .color(Color.red.opacity(0.16)))
                    }

                    // Strict 3-way pause strips
                    for pause in visiblePauses where pause.endVisualX >= domainLo && pause.startVisualX <= domainHi {
                        let x1 = CGFloat(min(max((pause.startVisualX - domainLo) / domainSpan, 0), 1)) * size.width
                        let x2 = CGFloat(min(max((pause.endVisualX - domainLo) / domainSpan, 0), 1)) * size.width
                        let w = max(4, x2 - x1)
                        switch pause.kind {
                        case .auto:
                            ctx.fill(Path(CGRect(x: x1, y: 0, width: w, height: size.height)), with: .color(autoPauseStripColor.opacity(0.24)))
                            ctx.fill(Path(CGRect(x: x1, y: size.height - 4, width: w, height: 4)), with: .color(autoPauseStripColor.opacity(0.85)))
                        case .manual:
                            ctx.fill(Path(CGRect(x: x1, y: 0, width: w, height: size.height)), with: .color(manualPauseColor.opacity(0.18)))
                            var line = Path()
                            line.move(to: CGPoint(x: x1, y: 0))
                            line.addLine(to: CGPoint(x: x1, y: size.height))
                            ctx.stroke(line, with: .color(manualPauseColor), style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
                        case .unknown:
                            ctx.fill(Path(CGRect(x: x1, y: 0, width: w, height: size.height)), with: .color(unknownPauseColor.opacity(0.20)))
                            var line = Path()
                            line.move(to: CGPoint(x: x1, y: 0))
                            line.addLine(to: CGPoint(x: x1, y: size.height))
                            ctx.stroke(line, with: .color(unknownPauseColor), lineWidth: 1.5)
                        case .none:
                            break
                        }
                    }

                    // Plot-width-bounded metric curves (altitude preserves min/max peak envelope).
                    // The lines break at each strip instead of running through it (spec item 4);
                    // a hidden auto-pause has no width, so the lines close up across it.
                    if buckets.count >= 2 {
                        var speedPath = Path()
                        var altPath = Path()
                        var penDown = false
                        for b in buckets where b.pauseKind == .none {
                            let x = CGFloat(min(max((b.visualX - domainLo) / domainSpan, 0), 1)) * size.width
                            let sKmh = min(max(b.speedMps * 3.6, minSpeed), maxSpeed)
                            let sY = topPad + usableH - CGFloat((sKmh - minSpeed) / speedRange) * usableH
                            let aY = topPad + usableH - CGFloat((b.altitude - minAlt) / altRange) * usableH
                            if showAltitude, b.maxAltitude > b.minAltitude {
                                let aMinY = topPad + usableH - CGFloat((b.minAltitude - minAlt) / altRange) * usableH
                                let aMaxY = topPad + usableH - CGFloat((b.maxAltitude - minAlt) / altRange) * usableH
                                var env = Path()
                                env.move(to: CGPoint(x: x, y: aMaxY))
                                env.addLine(to: CGPoint(x: x, y: aMinY))
                                ctx.stroke(env, with: .color(BrandColor.chartAltitude.opacity(0.55)), lineWidth: 1.5)
                            }
                            if !penDown || b.startsNewSegment {
                                speedPath.move(to: CGPoint(x: x, y: sY))
                                altPath.move(to: CGPoint(x: x, y: aY))
                            } else {
                                speedPath.addLine(to: CGPoint(x: x, y: sY))
                                altPath.addLine(to: CGPoint(x: x, y: aY))
                            }
                            penDown = true
                        }
                        ctx.stroke(speedPath, with: .color(BrandColor.chartSpeed), lineWidth: 2.2)
                        if showAltitude {
                            ctx.stroke(altPath, with: .color(BrandColor.chartAltitude), lineWidth: 2.0)
                        }
                    }

                    // Scrub marker aligned with raw sample + value pills matching CombinedMetricLineChart
                    if !readModel.samples.isEmpty {
                        let idx = min(max(scrubIndex, 0), readModel.samples.count - 1)
                        let sX = readModel.visualX[idx]
                        if sX >= domainLo && sX <= domainHi {
                            let x = CGFloat(min(max((sX - domainLo) / domainSpan, 0), 1)) * size.width
                            var rule = Path()
                            rule.move(to: CGPoint(x: x, y: 0))
                            rule.addLine(to: CGPoint(x: x, y: size.height))
                            ctx.stroke(rule, with: .color(Color(UIColor.label).opacity(0.75)), lineWidth: 2)

                            let s = readModel.samples[idx]
                            let sY = topPad + usableH - CGFloat((min(max(s.speedMps * 3.6, minSpeed), maxSpeed) - minSpeed) / speedRange) * usableH
                            let aY = topPad + usableH - CGFloat((s.altitudeMeters - minAlt) / altRange) * usableH
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: sY - 4, width: 8, height: 8)), with: .color(BrandColor.chartSpeed))
                            if showAltitude {
                                ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: aY - 4, width: 8, height: 8)), with: .color(BrandColor.chartAltitude))
                            }

                            let speedLabel = UnitFormatter.speed(mps: s.speedMps, unit: unitSettings.unit)
                            let speedText = ctx.resolve(Text(speedLabel).font(.caption2.bold()).foregroundColor(.white))
                            let speedSize = speedText.measure(in: CGSize(width: size.width, height: 24))
                            let sPillW = speedSize.width + 12
                            let sPillH = speedSize.height + 6
                            let sPillX = (x + 8 + sPillW < size.width) ? (x + 8) : max(4, x - 8 - sPillW)
                            let sPillY = max(2, sY - sPillH - 4)
                            let sRect = CGRect(x: sPillX, y: sPillY, width: sPillW, height: sPillH)
                            ctx.fill(Path(roundedRect: sRect, cornerRadius: 4), with: .color(BrandColor.chartSpeed.opacity(0.92)))
                            ctx.draw(speedText, at: CGPoint(x: sRect.midX, y: sRect.midY))

                            if showAltitude {
                                let altLabel = String(format: "%.1f m", s.altitudeMeters)
                                let altText = ctx.resolve(Text(altLabel).font(.caption2.bold()).foregroundColor(.white))
                                let altSize = altText.measure(in: CGSize(width: size.width, height: 24))
                                let aPillW = altSize.width + 12
                                let aPillH = altSize.height + 6
                                let aPillX = (x + 8 + aPillW < size.width) ? (x + 8) : max(4, x - 8 - aPillW)
                                let aPillY = min(size.height - aPillH - 2, aY + 6)
                                let aRect = CGRect(x: aPillX, y: aPillY, width: aPillW, height: aPillH)
                                ctx.fill(Path(roundedRect: aRect, cornerRadius: 4), with: .color(BrandColor.chartAltitude.opacity(0.92)))
                                ctx.draw(altText, at: CGPoint(x: aRect.midX, y: aRect.midY))
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        let frac = Double(min(max(value.location.x / width, 0), 1))
                        let targetX = domainLo + frac * domainSpan
                        // Strips are thin now; keep a 44 pt tap target around each (spec item 5).
                        let minHalf = RideChartReadModel.pauseStripMinTapTarget * 0.5 / Double(width) * domainSpan
                        let hitPause = RideChartReadModel.pauseStrip(at: targetX, in: visiblePauses, minHalfWidth: minHalf)
                        let now = Date()
                        let isDoubleTap = now.timeIntervalSince(lastTapTime) < 0.32 && abs(value.location.x - lastTapX) < 36
                        lastTapTime = now
                        lastTapX = value.location.x
                        if isDoubleTap && readModel.maxVisualX > 0 {
                            if let hitPause {
                                let pad = max(hitPause.endVisualX - hitPause.startVisualX, readModel.maxVisualX * 0.01) * 0.5
                                viewport = viewport.focusInterval(
                                    start: (hitPause.startVisualX - pad) / readModel.maxVisualX,
                                    end: (hitPause.endVisualX + pad) / readModel.maxVisualX
                                )
                            } else {
                                let half = max(viewport.span * 0.25, RideChartViewport.minSpan * 0.5)
                                let centerFrac = targetX / readModel.maxVisualX
                                viewport = viewport.focusInterval(start: centerFrac - half, end: centerFrac + half)
                            }
                        }
                        if let hitPause {
                            onScrub(min(max(hitPause.startRawIndex, 0), max(0, points.count - 1)))
                        } else {
                            onScrub(min(max(readModel.nearestRawIndex(forVisualX: targetX), 0), max(0, points.count - 1)))
                        }
                        onScrubFinished()
                    }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8).onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        let frac = Double(min(max(value.location.x / width, 0), 1))
                        let targetX = domainLo + frac * domainSpan
                        onScrub(min(max(readModel.nearestRawIndex(forVisualX: targetX), 0), max(0, points.count - 1)))
                    }
                    .onEnded { value in
                        if abs(value.translation.width) > abs(value.translation.height) { onScrubFinished() }
                    }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            let base = pinchStartViewport ?? viewport
                            if pinchStartViewport == nil { pinchStartViewport = base }
                            let safeScale = Double(max(scale, 0.2))
                            let nextSpan = base.span / safeScale
                            viewport = base.zoomed(
                                toSpan: nextSpan,
                                anchorFraction: readModel.fraction(forRawIndex: scrubIndex)
                            )
                        }
                        .onEnded { _ in pinchStartViewport = nil }
                )
            }
            .frame(height: chartHeight)
            .padding(10)
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityDescription ?? ChartAccessibility.description(points: points, unit: unitSettings.unit))
            .accessibilityValue(accessibilityValueText(activePause: activePause))
            .accessibilityAction(named: Text(LocalizationHelper.localized("Zoom in"))) {
                viewport = viewport.zoomIn(anchorFraction: readModel.fraction(forRawIndex: scrubIndex))
            }
            .accessibilityAction(named: Text(LocalizationHelper.localized("Zoom out"))) {
                viewport = viewport.zoomOut(anchorFraction: readModel.fraction(forRawIndex: scrubIndex))
            }
            .accessibilityAction(named: Text(LocalizationHelper.localized("Full ride"))) {
                if let onFullRide { onFullRide() } else { viewport = .full }
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onScrub(min(scrubIndex + 1, max(0, points.count - 1)))
                case .decrement:
                    onScrub(max(scrubIndex - 1, 0))
                @unknown default:
                    return
                }
                onScrubFinished()
            }

            if viewport.isZoomed {
                GeometryReader { barGeo in
                    let barW = max(1, barGeo.size.width)
                    let thumbW = max(24, CGFloat(viewport.span) * barW)
                    let thumbX = min(max(CGFloat(viewport.startFraction) * barW, 0), barW - thumbW)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color(UIColor.tertiarySystemFill))
                            .frame(height: 8)
                        Capsule()
                            .fill(BrandColor.primary.opacity(0.85))
                            .frame(width: thumbW, height: 8)
                            .offset(x: thumbX)
                    }
                    .frame(height: 24)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let base = panStartViewport ?? viewport
                                if panStartViewport == nil { panStartViewport = base }
                                let deltaFrac = Double(value.translation.width / barW)
                                viewport = base.panBy(deltaFraction: deltaFrac)
                            }
                            .onEnded { _ in panStartViewport = nil }
                    )
                }
                .frame(height: 24)
                .padding(.horizontal, 4)
            }

            HStack {
                Text(formatInspectionDuration(startMoving))
                Spacer()
                Text(LocalizationHelper.localized("Moving time"))
                Spacer()
                Text(formatInspectionDuration(endMoving))
            }
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.horizontal, 4)
        }
    }

    private func accessibilityValueText(activePause: RideChartPauseInterval?) -> String {
        let clamped = min(max(scrubIndex, 0), max(0, readModel.samples.count - 1))
        let elapsed = formatInspectionDuration(readModel.elapsedMillis(forRawIndex: clamped))
        let speedStr = readModel.samples.indices.contains(clamped)
            ? UnitFormatter.speed(mps: readModel.samples[clamped].speedMps, unit: unitSettings.unit)
            : ""
        let base = speedStr.isEmpty
            ? "\(LocalizationHelper.localized("Elapsed")) \(elapsed)"
            : "\(LocalizationHelper.localized("Elapsed")) \(elapsed), \(speedStr)"
        guard let activePause else { return base }
        return "\(base), \(pauseIntervalLabel(for: activePause.kind)) \(formatInspectionDuration(activePause.elapsedDurationMillis))"
    }
}

struct SplitRideInspectionSheet: View {
    let recordedRuns: [[GPSPoint]]
    let gapJoins: [[CLLocationCoordinate2D]]
    let coordinates: [CLLocationCoordinate2D]
    let bounds: MapCameraBounds
    @Binding var cameraRegion: MKCoordinateRegion
    @Binding var mapStyle: TrackMeMapStyle
    let defaultRegion: MKCoordinateRegion
    let showRunWalkOverlay: Bool
    let ridePersona: RidePersona
    let displayRuns: [[CLLocationCoordinate2D]]
    let overviewClusters: [RouteMarkerCluster]
    let zoomedClusters: [RouteMarkerCluster]
    let rideStartDate: Date
    let unit: UnitSystem
    let points: [GPSPoint]
    let readModel: RideChartReadModel
    @Binding var viewport: RideChartViewport
    @Binding var showAutoPauses: Bool
    @Binding var scrubIndex: Int?
    let distanceTextAt: (Int) -> String
    let liveShareIntervals: [LiveShareInterval]
    @Environment(\.dismiss) private var dismiss
    @State private var mapMarkerIndex: Int?
    @State private var lastMarkerUpdate: ContinuousClock.Instant?
    @State private var cameraCommand = InspectionCameraCommand()

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                // Keep the MapKit view and its camera state alive when the panes change axis.
                let layout = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
                layout {
                    map.frame(
                        width: landscape ? geo.size.width * 0.55 : nil,
                        height: landscape ? nil : geo.size.height * 0.55
                    )
                    chart(height: landscape ? geo.size.height : geo.size.height * 0.45)
                }
            }
            .navigationTitle(LocalizationHelper.localized("Ride Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(LocalizationHelper.localized("Done")) { dismiss() }
                }
            }
        }
        .onAppear { mapMarkerIndex = scrubIndex ?? points.indices.last }
    }

    private var map: some View {
        SplitRideMapPane(
            recordedRuns: recordedRuns, gapJoins: gapJoins, coordinates: coordinates,
            bounds: bounds, cameraRegion: $cameraRegion, mapStyle: $mapStyle,
            scrubIndex: mapMarkerIndex, defaultRegion: defaultRegion,
            showRunWalkOverlay: showRunWalkOverlay, ridePersona: ridePersona,
            displayRuns: displayRuns, overviewClusters: overviewClusters, zoomedClusters: zoomedClusters,
            rideStartDate: rideStartDate, unit: unit, cameraCommand: cameraCommand,
            onSelectScrubIndex: { index in
                scrubIndex = index
                mapMarkerIndex = index
                let selected = readModel.fraction(forRawIndex: index)
                if !(viewport.startFraction...viewport.endFraction).contains(selected) {
                    viewport = viewport.panBy(deltaFraction: selected - (viewport.startFraction + viewport.endFraction) / 2)
                }
            },
            onFullRide: reset
        )
    }

    private func chart(height: CGFloat) -> some View {
        let selected = min(max(scrubIndex ?? points.count - 1, 0), max(points.count - 1, 0))
        let hasPauseControl = !readModel.autoPauseIntervals.isEmpty
        return VStack(spacing: 4) {
            if hasPauseControl {
                RideChartControlsBar(
                    viewport: viewport, showAutoPauses: showAutoPauses, hasAutoPauses: true,
                    onToggleAutoPauses: {
                        showAutoPauses.toggle()
                        TelemetryManager.shared.trackAutoPauseToggled(shown: showAutoPauses)
                    },
                    onReset: reset, showFullRide: false
                )
            }
            if readModel.isPlottable {
                RideBoundedInspectionChart(
                    points: points, readModel: readModel, viewport: $viewport,
                    showAutoPauses: showAutoPauses, scrubIndex: selected,
                    onScrub: { index in
                        scrubIndex = index
                        let now = ContinuousClock.now
                        if lastMarkerUpdate.map({ $0.duration(to: now) >= .milliseconds(50) }) ?? true {
                            mapMarkerIndex = index
                            lastMarkerUpdate = now
                        }
                    },
                    liveShareIntervals: liveShareIntervals,
                    chartHeight: max(60, height - (hasPauseControl ? 147 : 110)),
                    onScrubFinished: commitScrub, onFullRide: reset
                )
                RideInspectorSummaryRow(
                    readModel: readModel, scrubIndex: selected, distanceText: distanceTextAt(selected),
                    isLiveWindow: points.indices.contains(selected) && LiveShareIntervals.containsDate(
                        liveShareIntervals, date: points[selected].timestamp
                    ),
                    showAutoPauses: showAutoPauses
                )
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: reset) {
                Label(LocalizationHelper.localized("Full ride"), systemImage: "arrow.counterclockwise")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.thinMaterial, in: Capsule())
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func commitScrub() {
        mapMarkerIndex = scrubIndex
        lastMarkerUpdate = ContinuousClock.now
        cameraCommand = InspectionCameraCommand(index: scrubIndex)
    }

    private func reset() {
        viewport = .full
        cameraRegion = defaultRegion
        cameraCommand = InspectionCameraCommand(reset: true)
    }
}

struct InspectionCameraCommand: Equatable {
    private let revision = UUID()
    var index: Int?
    var reset = false
}

private struct SplitRideMapPane: View {
    let recordedRuns: [[GPSPoint]]
    let gapJoins: [[CLLocationCoordinate2D]]
    let coordinates: [CLLocationCoordinate2D]
    let bounds: MapCameraBounds
    @Binding var cameraRegion: MKCoordinateRegion
    @Binding var mapStyle: TrackMeMapStyle
    let scrubIndex: Int?
    let defaultRegion: MKCoordinateRegion
    let showRunWalkOverlay: Bool
    let ridePersona: RidePersona
    let displayRuns: [[CLLocationCoordinate2D]]
    let overviewClusters: [RouteMarkerCluster]
    let zoomedClusters: [RouteMarkerCluster]
    let rideStartDate: Date
    let unit: UnitSystem
    let onSelectScrubIndex: ((Int) -> Void)?
    let cameraCommand: InspectionCameraCommand
    let onFullRide: () -> Void

    @State private var position: MapCameraPosition
    @State private var activePassCluster: RouteMarkerCluster? = nil
    @State private var visibleClusters: [RouteMarkerCluster] = []
    @State private var displayedRegion: MKCoordinateRegion

    init(
        recordedRuns: [[GPSPoint]],
        gapJoins: [[CLLocationCoordinate2D]],
        coordinates: [CLLocationCoordinate2D],
        bounds: MapCameraBounds,
        cameraRegion: Binding<MKCoordinateRegion>,
        mapStyle: Binding<TrackMeMapStyle>,
        scrubIndex: Int?,
        defaultRegion: MKCoordinateRegion,
        showRunWalkOverlay: Bool = false,
        ridePersona: RidePersona = .auto,
        displayRuns: [[CLLocationCoordinate2D]] = [],
        overviewClusters: [RouteMarkerCluster] = [],
        zoomedClusters: [RouteMarkerCluster] = [],
        rideStartDate: Date = Date(),
        unit: UnitSystem = .metric,
        cameraCommand: InspectionCameraCommand,
        onSelectScrubIndex: ((Int) -> Void)? = nil,
        onFullRide: @escaping () -> Void
    ) {
        self.recordedRuns = recordedRuns
        self.gapJoins = gapJoins
        self.coordinates = coordinates
        self.bounds = bounds
        self._cameraRegion = cameraRegion
        self._mapStyle = mapStyle
        self.scrubIndex = scrubIndex
        self.defaultRegion = defaultRegion
        self.cameraCommand = cameraCommand
        self.onFullRide = onFullRide
        self._displayedRegion = State(initialValue: cameraRegion.wrappedValue)
        self.showRunWalkOverlay = showRunWalkOverlay
        self.ridePersona = ridePersona
        self.displayRuns = displayRuns
        self.overviewClusters = overviewClusters
        self.zoomedClusters = zoomedClusters
        self.rideStartDate = rideStartDate
        self.unit = unit
        self.onSelectScrubIndex = onSelectScrubIndex
        self._position = State(initialValue: .region(cameraRegion.wrappedValue))
    }

    var body: some View {
        let isOverviewScale = max(displayedRegion.span.latitudeDelta, displayedRegion.span.longitudeDelta) > 0.012
        let runStrokeWidth = showRunWalkOverlay
            ? RunWalkRouteOverlay.strokeWidthPt(persona: ridePersona, isZoomedIn: !isOverviewScale)
            : 5.0
        let linesToDraw: [[CLLocationCoordinate2D]] = showRunWalkOverlay && !displayRuns.isEmpty
            ? displayRuns
            : recordedRuns.filter { $0.count >= 2 }.map { $0.map(\.coordinate) }

        GeometryReader { layout in
            MapReader { proxy in
                Map(position: $position, bounds: bounds) {
                ForEach(Array(linesToDraw.enumerated()), id: \.offset) { _, line in
                    if line.count >= 2 {
                        MapPolyline(coordinates: line)
                            .stroke(BrandColor.primary, lineWidth: runStrokeWidth)
                    }
                }
                ForEach(showRunWalkOverlay ? visibleClusters : []) { cluster in
                    let selectedMarker = scrubIndex.flatMap { idx in cluster.markers.first { $0.rawIndex == idx } }
                    Annotation(cluster.label, coordinate: cluster.coordinate, anchor: .bottom) {
                        Button {
                            if cluster.isMultiPass {
                                activePassCluster = cluster
                            } else if let first = cluster.markers.first {
                                onSelectScrubIndex?(min(max(first.rawIndex, 0), max(0, coordinates.count - 1)))
                            }
                        } label: {
                            RouteDistanceShieldView(
                                label: cluster.label,
                                highlighted: selectedMarker != nil,
                                bearingDegrees: selectedMarker?.bearingDegrees
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    .annotationTitles(.hidden)
                }
                ForEach(Array(gapJoins.enumerated()), id: \.offset) { _, join in
                    MapPolyline(coordinates: join)
                        .stroke(
                            BrandColor.primary.opacity(0.55),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 10])
                        )
                }
                if let first = coordinates.first {
                    Marker(LocalizationHelper.localized("Map Start"), coordinate: first).tint(BrandColor.primary)
                }
                if let last = coordinates.last {
                    Marker(LocalizationHelper.localized("Finish"), coordinate: last).tint(BrandColor.destructive)
                }
                if let idx = scrubIndex, coordinates.indices.contains(idx) {
                    Annotation("Scrubber", coordinate: coordinates[idx]) {
                        Circle()
                            .fill(BrandColor.primary)
                            .frame(width: 16, height: 16)
                            .overlay(Circle().stroke(Color.white, lineWidth: 3))
                            .shadow(radius: 3)
                    }
                }
            }
                .mapStyle(mapStyle.mapKitStyle)
                .onMapCameraChange(frequency: .continuous) { context in
                    displayedRegion = context.region
                    updateMarkers(proxy, size: layout.size, region: context.region)
                }
                .onMapCameraChange(frequency: .onEnd) { context in
                    cameraRegion = context.region
                }
                .onChange(of: layout.size, initial: true) { _, size in
                    updateMarkers(proxy, size: size, region: displayedRegion)
                }
                .onChange(of: cameraCommand) { _, command in
                    if command.reset {
                        position = .region(defaultRegion)
                    } else if let index = command.index, coordinates.indices.contains(index) {
                        position = .region(MKCoordinateRegion(center: coordinates[index], span: displayedRegion.span))
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text(LocalizationHelper.localized("Map")))
                .accessibilityAction(named: Text(LocalizationHelper.localized("Zoom in"))) { zoom(0.5) }
                .accessibilityAction(named: Text(LocalizationHelper.localized("Zoom out"))) { zoom(2) }
                .accessibilityAction(named: Text(LocalizationHelper.localized("Full ride"))) { onFullRide() }
                .overlay(alignment: .topTrailing) {
                    MapStyleMenu(selection: $mapStyle) {
                        Image(systemName: "map")
                            .font(.headline)
                            .padding(12)
                            .background(.regularMaterial, in: Circle())
                    }
                    .padding(8)
                }
            }
        }
        .sheet(item: $activePassCluster) { cluster in
            RoutePassPickerSheet(
                cluster: cluster,
                rideStartDate: rideStartDate,
                unit: unit,
                onSelectRawIndex: { selectedIdx in
                    onSelectScrubIndex?(min(max(selectedIdx, 0), max(0, coordinates.count - 1)))
                }
            )
        }
    }

    private func updateMarkers(_ proxy: MapProxy, size: CGSize, region: MKCoordinateRegion) {
        let overview = max(region.span.latitudeDelta, region.span.longitudeDelta) > 0.012
        let clusters = showRunWalkOverlay ? (overview ? overviewClusters : zoomedClusters) : []
        let next = InspectionViewport.spaced(clusters, in: size) { proxy.convert($0.coordinate, to: .local) }
        if visibleClusters != next { visibleClusters = next }
    }

    private func zoom(_ scale: Double) {
        let span = MKCoordinateSpan(
            latitudeDelta: min(170, displayedRegion.span.latitudeDelta * scale),
            longitudeDelta: min(350, displayedRegion.span.longitudeDelta * scale)
        )
        position = .region(MKCoordinateRegion(center: displayedRegion.center, span: span))
    }

}

private func formatBearingDegrees(_ bearingDegrees: Double) -> String {
    let normalized = (bearingDegrees.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    return "\(Int(normalized.rounded()) % 360)°"
}

/// TASK-420 (R2): upright white numeral on contrasting route shield for completed km/mi.
struct RouteDistanceShieldView: View {
    let label: String
    let highlighted: Bool
    var bearingDegrees: Double? = nil

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption2.bold())
                .foregroundColor(.white)
            if let bearingDegrees {
                Image(systemName: "arrow.up")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(.white)
                    .rotationEffect(.degrees(bearingDegrees))
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            highlighted
                ? Color(red: 8.0 / 255.0, green: 145.0 / 255.0, blue: 178.0 / 255.0)
                : Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0),
            in: Capsule()
        )
        .overlay(Capsule().stroke(Color.white, lineWidth: 1.5))
        .shadow(radius: 2)
    }
}

/// TASK-420 (R2): time-ordered pass picker for colliding lap markers (e.g. `"2 · 5"`).
struct RoutePassPickerSheet: View {
    let cluster: RouteMarkerCluster
    let rideStartDate: Date
    let unit: UnitSystem
    let onSelectRawIndex: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(cluster.markers) { marker in
                let startMs = Int64((rideStartDate.timeIntervalSince1970 * 1_000.0).rounded())
                let elapsedMs = max(0, marker.timestampMillis - startMs)
                Button {
                    onSelectRawIndex(marker.rawIndex)
                    dismiss()
                } label: {
                    HStack {
                        HStack(spacing: 6) {
                            Text("\(marker.unitNumber) \(unit == .imperial ? "mi" : "km")")
                                .font(.headline)
                                .foregroundColor(.primary)
                            Image(systemName: "arrow.up")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.secondary)
                                .rotationEffect(.degrees(marker.bearingDegrees))
                                .accessibilityHidden(true)
                            Text(formatBearingDegrees(marker.bearingDegrees))
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text("\(LocalizationHelper.localized("Elapsed")) \(formatInspectionDuration(elapsedMs))")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(LocalizationHelper.localized("Select pass"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LocalizationHelper.localized("Cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
