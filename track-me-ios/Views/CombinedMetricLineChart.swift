import Charts
import SwiftUI

struct NormalizedMetricPoint: Identifiable, Equatable {
    let id: Int
    let timestamp: Date
    let speedNormalized: Double
    let altitudeNormalized: Double
    /// Metres per second. NOT km/h — `UnitFormatter.speed(mps:)` does that conversion.
    let rawSpeedMetersPerSecond: Double
    let rawAltitude: Double
}

struct CombinedMetricChartSeries: Equatable {
    let validPoints: [GPSPoint]
    let normalizedPoints: [NormalizedMetricPoint]
    let xDomain: ClosedRange<Date>?

    var isPlottable: Bool {
        normalizedPoints.count >= 2 && xDomain != nil
    }
}

/// Guards Swift Charts against degenerate domains (`0`/`1` point, zero time span, or non-finite
/// metrics) that trap inside `_Charts_getAxisMarkWitnessTable` (`EXC_BREAKPOINT`).
enum CombinedMetricChartPolicy {
    static func buildSeries(from points: [GPSPoint]) -> CombinedMetricChartSeries {
        // Keep the index used by RideDetailView's map and trip summary when dropping bad points.
        let indexedPoints = points.sorted { lhs, rhs in
            guard lhs.timestamp.timeIntervalSince1970.isFinite else { return false }
            return !rhs.timestamp.timeIntervalSince1970.isFinite || lhs.timestamp < rhs.timestamp
        }.enumerated().filter {
            $0.element.timestamp.timeIntervalSince1970.isFinite &&
                $0.element.speed.isFinite && $0.element.altitude.isFinite
        }
        let sorted = indexedPoints.map(\.element)
        guard let first = sorted.first?.timestamp,
              let last = sorted.last?.timestamp,
              sorted.count >= 2,
              first < last else {
            return CombinedMetricChartSeries(validPoints: sorted, normalizedPoints: [], xDomain: nil)
        }

        let sanitizedSpeedsMps = sorted.map { max(0.0, $0.speed) }
        let speedsKmh = sanitizedSpeedsMps.map { $0 * 3.6 }
        let altitudes = sorted.map(\.altitude)
        let rawMinSpeed = speedsKmh.min() ?? 0
        let rawMaxSpeed = speedsKmh.max() ?? 0
        let speedRange = rawMaxSpeed > rawMinSpeed ? rawMaxSpeed - rawMinSpeed : 1
        let minSpeed = rawMinSpeed - speedRange * 0.1
        let maxSpeed = rawMaxSpeed + speedRange * 0.1
        let rawMinAltitude = altitudes.min() ?? 0
        let rawMaxAltitude = altitudes.max() ?? 0
        let altitudeRange = rawMaxAltitude > rawMinAltitude ? rawMaxAltitude - rawMinAltitude : 1
        let minAltitude = rawMinAltitude - altitudeRange * 0.1
        let maxAltitude = rawMaxAltitude + altitudeRange * 0.1

        let speedDenom = maxSpeed - minSpeed
        let altitudeDenom = maxAltitude - minAltitude
        guard speedDenom > 0, speedDenom.isFinite, altitudeDenom > 0, altitudeDenom.isFinite else {
            return CombinedMetricChartSeries(validPoints: sorted, normalizedPoints: [], xDomain: nil)
        }

        let normalized: [NormalizedMetricPoint] = sorted.enumerated().compactMap { index, point in
            let sNorm = (speedsKmh[index] - minSpeed) / speedDenom
            let aNorm = (altitudes[index] - minAltitude) / altitudeDenom
            guard sNorm.isFinite, aNorm.isFinite else { return nil }
            return NormalizedMetricPoint(
                id: indexedPoints[index].offset,
                timestamp: point.timestamp,
                speedNormalized: min(1.0, max(0.0, sNorm)),
                altitudeNormalized: min(1.0, max(0.0, aNorm)),
                // Metres per second, deliberately: `speeds` above is already km/h, and the
                // annotation hands this to `UnitFormatter.speed(mps:)`, which converts again.
                // Passing the km/h value there multiplied speed by 3.6 twice — a bike at 7.6 m/s
                // rendered as "98.2 km/h". The old synthetic fixture topped out at 4.13 m/s, which
                // mis-rendered as a believable 53 km/h, which is why this survived review.
                rawSpeedMetersPerSecond: sanitizedSpeedsMps[index],
                rawAltitude: point.altitude
            )
        }

        guard normalized.count >= 2,
              let normFirst = normalized.first?.timestamp,
              let normLast = normalized.last?.timestamp,
              normFirst < normLast else {
            return CombinedMetricChartSeries(validPoints: sorted, normalizedPoints: [], xDomain: nil)
        }

        return CombinedMetricChartSeries(
            validPoints: sorted,
            normalizedPoints: normalized,
            xDomain: normFirst...normLast
        )
    }
}

/// Reusable speed/elevation chart shared by ride detail and the onboarding history demo.
struct CombinedMetricLineChart: View {
    static var speedSeriesName: String { LocalizationHelper.localized("Speed") }
    // TASK-449: its own key, because "Elevation" alone is the gain label in German ("Höhenmeter").
    static var altitudeSeriesName: String { LocalizationHelper.localized("Chart Elevation") }

    let points: [GPSPoint]
    let scrubIndex: Int?
    var onScrub: ((Int) -> Void)? = nil
    var liveShareIntervals: [LiveShareInterval] = []

    @ObservedObject private var unitSettings = UnitSettings.shared

    private var liveCyan: Color {
        Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0)
    }

    private func clippedLiveShareWindows(for points: [NormalizedMetricPoint]) -> [(start: Date, end: Date)] {
        guard let first = points.first?.timestamp,
              let last = points.last?.timestamp,
              first < last,
              !liveShareIntervals.isEmpty else {
            return []
        }
        return liveShareIntervals.compactMap { interval in
            guard interval.startDate.timeIntervalSince1970.isFinite,
                  interval.endDate.timeIntervalSince1970.isFinite else { return nil }
            let clippedStart = max(first, interval.startDate)
            let clippedEnd = min(last, interval.endDate)
            guard clippedStart < clippedEnd else { return nil }
            return (start: clippedStart, end: clippedEnd)
        }
    }

    var body: some View {
        let series = CombinedMetricChartPolicy.buildSeries(from: points)
        let normalizedPoints = series.normalizedPoints
        let gaps = series.isPlottable
            ? ChartAccessibility.signalGaps(for: series.validPoints.map {
                ChartSample(timestamp: $0.timestamp, speedMetersPerSecond: max(0, $0.speed), altitudeMeters: $0.altitude)
            }).filter { $0.start < $0.end }
            : []
        let liveWindows = series.isPlottable ? clippedLiveShareWindows(for: normalizedPoints) : []

        if let xDomain = series.xDomain, normalizedPoints.count >= 2 {
            Chart {
                ForEach(Array(liveWindows.enumerated()), id: \.offset) { _, window in
                    RectangleMark(
                        xStart: .value("Live share start", window.start),
                        xEnd: .value("Live share end", window.end)
                    )
                    .foregroundStyle(liveCyan.opacity(0.16))

                    RuleMark(x: .value("Live share start", window.start))
                        .foregroundStyle(liveCyan.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))

                    RuleMark(x: .value("Live share end", window.end))
                        .foregroundStyle(liveCyan.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }

                // Keep gap bands behind the metric lines and derive them from the same samples used by
                // the VoiceOver summary.
                ForEach(Array(gaps.enumerated()), id: \.offset) { _, gap in
                    RectangleMark(
                        xStart: .value("Gap start", gap.start),
                        xEnd: .value("Gap end", gap.end)
                    )
                    .foregroundStyle(Color.red.opacity(0.30))
                }

                ForEach(normalizedPoints) { point in
                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value("Value", point.speedNormalized)
                    )
                    .foregroundStyle(by: .value("Metric", Self.speedSeriesName))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }

                ForEach(normalizedPoints) { point in
                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value("Value", point.altitudeNormalized)
                    )
                    .foregroundStyle(by: .value("Metric", Self.altitudeSeriesName))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                }

                if let point = normalizedPoints.first(where: { $0.id == scrubIndex }) {
                    RuleMark(x: .value("Selected", point.timestamp))
                        .foregroundStyle(Color.gray.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5]))

                    PointMark(
                        x: .value("Selected", point.timestamp),
                        y: .value("Value", point.speedNormalized)
                    )
                    .foregroundStyle(by: .value("Metric", Self.speedSeriesName))
                    .annotation(position: .top, alignment: .center) {
                        Text(UnitFormatter.speed(mps: point.rawSpeedMetersPerSecond, unit: unitSettings.unit))
                            // The chart summary/scrubber remains the primary VoiceOver path; keep these
                            // visual annotations readable without covering the plot.
                            .font(.caption2.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(BrandColor.chartSpeed)
                            .foregroundColor(.white)
                            .cornerRadius(4)
                    }

                    PointMark(
                        x: .value("Selected", point.timestamp),
                        y: .value("Value", point.altitudeNormalized)
                    )
                    .foregroundStyle(by: .value("Metric", Self.altitudeSeriesName))
                    .annotation(position: .bottom, alignment: .center) {
                        Text(String(format: "%.1f m", point.rawAltitude))
                            .font(.caption2.bold())
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(BrandColor.chartAltitude)
                            .foregroundColor(.white)
                            .cornerRadius(4)
                    }
                }
            }
            // TASK-241: Swift Charts prints the *series name* in the legend, so a raw "Speed" string
            // stayed English on an otherwise French chart. The name is localized once and used for both
            // the series and the colour scale — they are matched by value, so they cannot be allowed to
            // drift apart or the colours detach from the legend.
            .chartForegroundStyleScale([
                Self.speedSeriesName: BrandColor.chartSpeed,
                Self.altitudeSeriesName: BrandColor.chartAltitude
            ])
            .chartXScale(domain: xDomain)
            .chartYScale(domain: 0.0...1.0)
            .chartLegend(position: .top, alignment: .leading)
            .frame(height: 200)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if onScrub != nil, let plotFrame = proxy.plotFrame {
                        let frame = geometry[plotFrame]
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                                select(at: value.location.x - frame.minX, proxy: proxy, points: normalizedPoints)
                            })
                            .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
                                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                                select(at: value.location.x - frame.minX, proxy: proxy, points: normalizedPoints)
                            })
                    }
                }
            }
            .padding()
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(12)
            // Swift Charts' default per-point audio graph is meaningless with hundreds of points;
            // speak a single summary sentence instead.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                ChartAccessibility.description(points: series.validPoints, unit: unitSettings.unit)
            )
            .accessibilityValue(selectionDescription(in: normalizedPoints))
            .accessibilityAdjustableAction { direction in
                let selected = scrubIndex ?? normalizedPoints.last?.id ?? 0
                let next: NormalizedMetricPoint?
                switch direction {
                case .increment: next = normalizedPoints.first { $0.id > selected }
                case .decrement: next = normalizedPoints.last { $0.id < selected }
                @unknown default: next = nil
                }
                if let next { onScrub?(next.id) }
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(LocalizationHelper.localized("Speed & Altitude"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 200)
            .padding()
            .background(Color(UIColor.secondarySystemBackground))
            .cornerRadius(12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                ChartAccessibility.description(points: series.validPoints, unit: unitSettings.unit)
            )
        }
    }

    private func select(at x: CGFloat, proxy: ChartProxy, points: [NormalizedMetricPoint]) {
        guard let date: Date = proxy.value(atX: max(0, min(proxy.plotSize.width, x))),
              let point = points.min(by: {
                  abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
              }) else { return }
        onScrub?(point.id)
    }

    private func selectionDescription(in points: [NormalizedMetricPoint]) -> String {
        guard let point = scrubIndex.flatMap({ index in points.first { $0.id == index } }) ?? points.last else { return "" }
        return point.timestamp.formatted(date: .omitted, time: .standard) + " · " +
            UnitFormatter.speed(mps: point.rawSpeedMetersPerSecond, unit: unitSettings.unit)
    }
}
