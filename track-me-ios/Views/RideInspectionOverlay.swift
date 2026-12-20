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
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void
    let onReset: () -> Void
    let onExpand: (() -> Void)?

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

            Button(action: onZoomOut) {
                Image(systemName: "minus.magnifyingglass")
                    .font(.subheadline)
                    .frame(width: 32, height: 32)
            }
            .disabled(!viewport.isZoomed)
            .accessibilityLabel(LocalizationHelper.localized("Zoom out"))

            Button(action: onZoomIn) {
                Image(systemName: "plus.magnifyingglass")
                    .font(.subheadline)
                    .frame(width: 32, height: 32)
            }
            .disabled(viewport.span <= RideChartViewport.minSpan + 0.001)
            .accessibilityLabel(LocalizationHelper.localized("Zoom in"))

            if viewport.isZoomed {
                Button(LocalizationHelper.localized("Full ride"), action: onReset)
                    .font(.caption.weight(.semibold))
            }

            if let onExpand {
                Button(action: onExpand) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel(LocalizationHelper.localized("Expand chart"))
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
                        Text(text)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(color.opacity(0.18), in: Capsule())
                            .foregroundStyle(color)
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

    @ObservedObject private var unitSettings = UnitSettings.shared
    @State private var lastMagnification: CGFloat = 1.0

    var body: some View {
        let domain = readModel.domain(for: viewport)
        let domainLo = domain.low
        let domainHi = domain.high
        let domainSpan = max(1.0, domainHi - domainLo)
        let visiblePauses = readModel.visiblePauseIntervals(showAutoPauses: showAutoPauses)

        let speedsKmh = readModel.samples.map { $0.speedMps * 3.6 }
        let alts = readModel.samples.map(\.altitudeMeters)
        let rawMinSpeed = speedsKmh.min() ?? 0
        let rawMaxSpeed = speedsKmh.max() ?? 1
        let speedPad = max(rawMaxSpeed - rawMinSpeed, 1.0) * 0.1
        let minSpeed = rawMinSpeed - speedPad
        let maxSpeed = rawMaxSpeed + speedPad
        let speedRange = max(1.0, maxSpeed - minSpeed)

        let rawMinAlt = alts.min() ?? 0
        let rawMaxAlt = alts.max() ?? 1
        let altPad = max(rawMaxAlt - rawMinAlt, 1.0) * 0.1
        let minAlt = rawMinAlt - altPad
        let maxAlt = rawMaxAlt + altPad
        let altRange = max(1.0, maxAlt - minAlt)

        let startMoving = readModel.movingMillis(forRawIndex: readModel.nearestRawIndex(forVisualX: domainLo))
        let endMoving = readModel.movingMillis(forRawIndex: readModel.nearestRawIndex(forVisualX: domainHi))

        let activePause = readModel.pauseInterval(containing: scrubIndex).flatMap {
            ($0.kind != .auto || showAutoPauses) ? $0 : nil
        }

        VStack(spacing: 4) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let height = max(1, geometry.size.height)
                let topPad: CGFloat = 20
                let bottomPad: CGFloat = 12
                let usableH = max(1, height - topPad - bottomPad)
                let buckets = readModel.buildBuckets(
                    viewport: viewport,
                    plotWidthPx: Int(width),
                    includeRawIndex: scrubIndex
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

                    // Plot-width-bounded metric curves
                    if buckets.count >= 2 {
                        var speedPath = Path()
                        var altPath = Path()
                        for (i, b) in buckets.enumerated() {
                            let x = CGFloat(min(max((b.visualX - domainLo) / domainSpan, 0), 1)) * size.width
                            let sKmh = min(max(b.speedMps * 3.6, minSpeed), maxSpeed)
                            let sY = topPad + usableH - CGFloat((sKmh - minSpeed) / speedRange) * usableH
                            let aY = topPad + usableH - CGFloat((b.altitude - minAlt) / altRange) * usableH
                            if i == 0 {
                                speedPath.move(to: CGPoint(x: x, y: sY))
                                altPath.move(to: CGPoint(x: x, y: aY))
                            } else {
                                speedPath.addLine(to: CGPoint(x: x, y: sY))
                                altPath.addLine(to: CGPoint(x: x, y: aY))
                            }
                        }
                        ctx.stroke(speedPath, with: .color(BrandColor.chartSpeed), lineWidth: 2.2)
                        ctx.stroke(altPath, with: .color(BrandColor.chartAltitude), lineWidth: 2.0)
                    }

                    // Scrub marker aligned with raw sample
                    if !readModel.samples.isEmpty {
                        let idx = min(max(scrubIndex, 0), readModel.samples.count - 1)
                        let sX = readModel.visualX[idx]
                        if sX >= domainLo && sX <= domainHi {
                            let x = CGFloat(min(max((sX - domainLo) / domainSpan, 0), 1)) * size.width
                            var rule = Path()
                            rule.move(to: CGPoint(x: x, y: 0))
                            rule.addLine(to: CGPoint(x: x, y: size.height))
                            ctx.stroke(rule, with: .color(.white.opacity(0.9)), lineWidth: 2)

                            let s = readModel.samples[idx]
                            let sY = topPad + usableH - CGFloat((min(max(s.speedMps * 3.6, minSpeed), maxSpeed) - minSpeed) / speedRange) * usableH
                            let aY = topPad + usableH - CGFloat((s.altitudeMeters - minAlt) / altRange) * usableH
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: sY - 4, width: 8, height: 8)), with: .color(BrandColor.chartSpeed))
                            ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: aY - 4, width: 8, height: 8)), with: .color(BrandColor.chartAltitude))
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    SpatialTapGesture().onEnded { value in
                        let frac = Double(min(max(value.location.x / width, 0), 1))
                        let targetX = domainLo + frac * domainSpan
                        if let hit = visiblePauses.first(where: { targetX >= $0.startVisualX && targetX <= max($0.endVisualX, $0.startVisualX + domainSpan * 0.02) }) {
                            onScrub(min(max(hit.startRawIndex, 0), max(0, points.count - 1)))
                        } else {
                            onScrub(min(max(readModel.nearestRawIndex(forVisualX: targetX), 0), max(0, points.count - 1)))
                        }
                    }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8).onChanged { value in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        let frac = Double(min(max(value.location.x / width, 0), 1))
                        let targetX = domainLo + frac * domainSpan
                        onScrub(min(max(readModel.nearestRawIndex(forVisualX: targetX), 0), max(0, points.count - 1)))
                    }
                )
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { scale in
                            let delta = Double(scale / lastMagnification)
                            lastMagnification = scale
                            if delta > 1.03 {
                                viewport = viewport.zoomIn(anchorFraction: readModel.fraction(forRawIndex: scrubIndex))
                            } else if delta < 0.97 {
                                viewport = viewport.zoomOut(anchorFraction: readModel.fraction(forRawIndex: scrubIndex))
                            }
                        }
                        .onEnded { _ in lastMagnification = 1.0 }
                )
            }
            .frame(height: chartHeight)
            .padding(10)
            .background(Color(UIColor.darkGray))
            .cornerRadius(12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ChartAccessibility.description(points: points, unit: unitSettings.unit))
            .accessibilityValue(accessibilityValueText(activePause: activePause))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onScrub(min(scrubIndex + 1, max(0, points.count - 1)))
                case .decrement:
                    onScrub(max(scrubIndex - 1, 0))
                @unknown default:
                    break
                }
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
        let elapsed = formatInspectionDuration(readModel.elapsedMillis(forRawIndex: scrubIndex))
        let base = "\(LocalizationHelper.localized("Elapsed")) \(elapsed)"
        guard let activePause else { return base }
        return "\(base), \(pauseIntervalLabel(for: activePause.kind)) \(formatInspectionDuration(activePause.elapsedDurationMillis))"
    }
}

struct ExpandedRideChartSheet: View {
    let points: [GPSPoint]
    let readModel: RideChartReadModel
    @Binding var viewport: RideChartViewport
    let showAutoPauses: Bool
    let onToggleAutoPauses: () -> Void
    @Binding var scrubIndex: Int?
    let distanceTextAt: (Int) -> String
    let liveShareIntervals: [LiveShareInterval]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let safeIdx = min(max(scrubIndex ?? max(0, points.count - 1), 0), max(0, points.count - 1))
        NavigationStack {
            VStack(spacing: 14) {
                RideChartControlsBar(
                    viewport: viewport,
                    showAutoPauses: showAutoPauses,
                    hasAutoPauses: !readModel.autoPauseIntervals.isEmpty,
                    onToggleAutoPauses: onToggleAutoPauses,
                    onZoomIn: { viewport = viewport.zoomIn(anchorFraction: readModel.fraction(forRawIndex: safeIdx)) },
                    onZoomOut: { viewport = viewport.zoomOut(anchorFraction: readModel.fraction(forRawIndex: safeIdx)) },
                    onReset: { viewport = .full },
                    onExpand: nil
                )
                RideBoundedInspectionChart(
                    points: points,
                    readModel: readModel,
                    viewport: $viewport,
                    showAutoPauses: showAutoPauses,
                    scrubIndex: safeIdx,
                    onScrub: { scrubIndex = $0 },
                    liveShareIntervals: liveShareIntervals,
                    chartHeight: 340
                )
                RideInspectorSummaryRow(
                    readModel: readModel,
                    scrubIndex: safeIdx,
                    distanceText: distanceTextAt(safeIdx),
                    isLiveWindow: points.indices.contains(safeIdx) && LiveShareIntervals.containsDate(liveShareIntervals, date: points[safeIdx].timestamp),
                    showAutoPauses: showAutoPauses
                )
                Spacer()
            }
            .padding()
            .navigationTitle(LocalizationHelper.localized("Speed & Altitude"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(LocalizationHelper.localized("Done")) { dismiss() }
                }
            }
        }
    }
}

struct ExpandedRideMapSheet: View {
    let recordedRuns: [[GPSPoint]]
    let gapJoins: [[CLLocationCoordinate2D]]
    let coordinates: [CLLocationCoordinate2D]
    let bounds: MapCameraBounds
    @Binding var cameraRegion: MKCoordinateRegion
    @Binding var mapStyle: TrackMeMapStyle
    let scrubIndex: Int?
    let onResetCamera: () -> MKCoordinateRegion
    @Environment(\.dismiss) private var dismiss

    @State private var position: MapCameraPosition

    init(
        recordedRuns: [[GPSPoint]],
        gapJoins: [[CLLocationCoordinate2D]],
        coordinates: [CLLocationCoordinate2D],
        bounds: MapCameraBounds,
        cameraRegion: Binding<MKCoordinateRegion>,
        mapStyle: Binding<TrackMeMapStyle>,
        scrubIndex: Int?,
        onResetCamera: @escaping () -> MKCoordinateRegion
    ) {
        self.recordedRuns = recordedRuns
        self.gapJoins = gapJoins
        self.coordinates = coordinates
        self.bounds = bounds
        self._cameraRegion = cameraRegion
        self._mapStyle = mapStyle
        self.scrubIndex = scrubIndex
        self.onResetCamera = onResetCamera
        self._position = State(initialValue: .region(cameraRegion.wrappedValue))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Map(position: $position, bounds: bounds) {
                ForEach(Array(recordedRuns.enumerated()), id: \.offset) { _, run in
                    if run.count >= 2 {
                        MapPolyline(coordinates: run.map(\.coordinate))
                            .stroke(BrandColor.primary, lineWidth: 5)
                    }
                }
                ForEach(Array(gapJoins.enumerated()), id: \.offset) { _, join in
                    MapPolyline(coordinates: join)
                        .stroke(
                            BrandColor.primary.opacity(0.55),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 10])
                        )
                }
                if let first = coordinates.first {
                    Marker("Start", coordinate: first).tint(BrandColor.primary)
                }
                if let last = coordinates.last {
                    Marker("Finish", coordinate: last).tint(BrandColor.destructive)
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
            .onMapCameraChange { context in
                cameraRegion = context.region
            }
            .ignoresSafeArea()

            HStack {
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundColor(.primary)
                        .padding(12)
                        .background(.regularMaterial, in: Circle())
                        .shadow(radius: 4)
                }
                .accessibilityLabel(LocalizationHelper.localized("Done"))

                Spacer()

                MapStyleMenu(selection: $mapStyle) {
                    Image(systemName: "map")
                        .font(.title3)
                        .foregroundColor(.primary)
                        .padding(12)
                        .background(.regularMaterial, in: Circle())
                        .shadow(radius: 4)
                }
            }
            .padding()

            VStack {
                Spacer()
                Button(action: {
                    let reset = onResetCamera()
                    cameraRegion = reset
                    position = .region(reset)
                }) {
                    Label(LocalizationHelper.localized("Full ride"), systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 4)
                }
                .padding(.bottom, 28)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// TASK-420 (R2): upright white numeral on contrasting route shield for completed km/mi.
struct RouteDistanceShieldView: View {
    let label: String
    let highlighted: Bool

    var body: some View {
        Text(label)
            .font(.caption2.bold())
            .foregroundColor(.white)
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
                        Text("\(marker.unitNumber) \(unit == .imperial ? "mi" : "km")")
                            .font(.headline)
                            .foregroundColor(.primary)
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
