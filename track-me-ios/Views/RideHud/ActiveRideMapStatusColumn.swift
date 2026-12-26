import SwiftUI

/// TASK-469 / SCOPE_1.9.8 §15 + `#artboard-Ride`: Top-left map status pills (compact GPS dot,
/// blinking pause icon only when paused, hands-free target icon with slash when off, Offline shield)
/// with the compact green-bordered Live chip directly beneath them.
struct ActiveRideMapStatusColumn: View {
    let model: ActiveRideMapStatusModel
    var onTapErrorPill: (() -> Void)? = nil
    var onTapLiveChip: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseOn = true

    private var neutralFill: Color {
        colorScheme == .dark ? Color(hex: 0x141C24).opacity(0.90) : Color.white.opacity(0.94)
    }

    private var neutralBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)
    }

    private var neutralForeground: Color {
        colorScheme == .dark ? Color.white : Color(hex: 0x0F172A)
    }

    private var pauseTint: Color {
        colorScheme == .dark ? Color(hex: 0x29B6F6) : Color(hex: 0x0284C7)
    }

    private var liveAccent: Color {
        colorScheme == .dark ? Color(hex: 0x22C55E) : Color(hex: 0x16A34A)
    }

    private var hasPulseAnimation: Bool {
        model.liveChip != nil || model.statusPills.contains(where: \.isBlinking)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StatusPillFlowLayout(spacing: 8) {
                ForEach(model.statusPills, id: \.id) { pill in
                    pillView(pill)
                }
            }

            if let liveChip = model.liveChip {
                let display = model.liveChipDisplay ?? ActiveRideMapStatusModel.LiveChipDisplay(
                    personaSystemImage: nil,
                    ridersCount: nil,
                    watchersCount: nil,
                    fallbackText: liveChip.text,
                    accessibilityLabel: liveChip.accessibilityLabel ?? liveChip.text
                )
                if let onTapLiveChip {
                    Button(action: onTapLiveChip) {
                        liveChipView(display)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isButton)
                } else {
                    liveChipView(display)
                }
            }

            if let powerSavePill = model.powerSavePill {
                pillLabel(powerSavePill)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            startPulseIfNeeded()
        }
        .onChange(of: reduceMotion) { _, _ in
            startPulseIfNeeded()
        }
        .onChange(of: hasPulseAnimation) { _, _ in
            startPulseIfNeeded()
        }
    }

    private func startPulseIfNeeded() {
        guard !reduceMotion, hasPulseAnimation else {
            withAnimation(nil) {
                pulseOn = true
            }
            return
        }
        pulseOn = true
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            pulseOn = false
        }
    }

    @ViewBuilder
    private func pillView(_ pill: ActiveRideMapStatusModel.Pill) -> some View {
        if pill.style == .error, let onTapErrorPill {
            Button(action: onTapErrorPill) {
                pillLabel(pill)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isButton)
        } else {
            pillLabel(pill)
        }
    }

    @ViewBuilder
    private func pillLabel(_ pill: ActiveRideMapStatusModel.Pill) -> some View {
        if let signal = pill.gpsSignal {
            HStack(spacing: 6) {
                Circle()
                    .fill(gpsDotColor(for: signal))
                    .frame(width: 8, height: 8)
                Text(pill.text)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(neutralForeground)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(neutralFill, in: Capsule())
            .overlay(Capsule().stroke(neutralBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pill.accessibilityLabel ?? pill.text)
        } else if pill.isIconOnly {
            ZStack {
                if pill.isBlinking {
                    Image(systemName: pill.systemImage)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(pauseTint)
                        .opacity(reduceMotion ? 1.0 : (pulseOn ? 1.0 : 0.55))
                } else {
                    ZStack {
                        Image(systemName: pill.systemImage)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(
                                pill.style == .highlight
                                    ? pauseTint
                                    : neutralForeground.opacity(pill.isSlashed ? 0.85 : 1.0)
                            )
                        if pill.isSlashed {
                            ZStack {
                                Rectangle()
                                    .fill(neutralFill)
                                    .frame(width: 20, height: 3.4)
                                Rectangle()
                                    .fill(neutralForeground.opacity(0.92))
                                    .frame(width: 19, height: 1.6)
                            }
                            .rotationEffect(.degrees(45))
                        }
                    }
                }
            }
            .frame(minWidth: 44, minHeight: 34)
            .frame(height: 34)
            .background(neutralFill, in: Capsule())
            .overlay(Capsule().stroke(neutralBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pill.accessibilityLabel ?? pill.text)
        } else {
            let base = Label(pill.text, systemImage: pill.systemImage)
                .font(.caption.weight(.bold))
                .foregroundStyle(foregroundColor(for: pill.style))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(minHeight: 34)
                .background(backgroundStyle(for: pill.style), in: Capsule())
                .shadow(color: .black.opacity(0.16), radius: 4, y: 2)

            if let a11y = pill.accessibilityLabel {
                base.accessibilityLabel(a11y)
            } else {
                base
            }
        }
    }

    private func liveChipView(_ display: ActiveRideMapStatusModel.LiveChipDisplay) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(liveAccent)
                .frame(width: 8, height: 8)
                .opacity(reduceMotion ? 1.0 : (pulseOn ? 1.0 : 0.55))

            if let riders = display.ridersCount {
                HStack(spacing: 4) {
                    Image(systemName: display.personaSystemImage ?? "figure.walk")
                        .font(.system(size: 12, weight: .bold))
                    Text("\(riders)")
                        .monospacedDigit()
                }
            }

            if let watchers = display.watchersCount {
                HStack(spacing: 4) {
                    Image(systemName: "eye")
                        .font(.system(size: 12, weight: .semibold))
                    Text("\(watchers)")
                        .monospacedDigit()
                }
            }

            if display.ridersCount == nil && display.watchersCount == nil {
                if let fallback = display.fallbackText, !fallback.isEmpty {
                    Text(fallback)
                        .lineLimit(1)
                } else {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(hex: 0x22C55E))
                }
            }
        }
        .font(.caption.weight(.bold))
        .foregroundStyle(neutralForeground)
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(neutralFill, in: Capsule())
        .overlay(
            Capsule().stroke(liveAccent.opacity(0.8), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.accessibilityLabel)
    }

    private func gpsDotColor(for signal: RideHudMetrics.GpsSignal) -> Color {
        switch signal {
        case .good: Color(hex: 0x22C55E)
        case .fair: Color(hex: 0xF59E0B)
        case .poor: Color(hex: 0xEF4444)
        }
    }

    private func backgroundStyle(for style: ActiveRideMapStatusModel.Style) -> AnyShapeStyle {
        switch style {
        case .neutral: AnyShapeStyle(neutralFill)
        case .caution: AnyShapeStyle(BrandColor.warning)
        case .error: AnyShapeStyle(BrandColor.destructive)
        case .highlight: AnyShapeStyle(BrandColor.cyanBright)
        case .success: AnyShapeStyle(BrandColor.success)
        }
    }

    private func foregroundColor(for style: ActiveRideMapStatusModel.Style) -> Color {
        switch style {
        case .neutral: neutralForeground
        case .caution: BrandColor.onWarning
        case .error, .success: .white
        case .highlight: BrandColor.navy900
        }
    }
}

private struct StatusPillFlowLayout: Layout {
    let spacing: CGFloat

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = makeRows(maxWidth: maxWidth, subviews: subviews)
        let contentWidth = rows.map(\.width).max() ?? 0
        let contentHeight = rows.map(\.height).reduce(0, +)
            + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? contentWidth, height: contentHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let rows = makeRows(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func makeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let additionalWidth = row.indices.isEmpty ? size.width : spacing + size.width
            if !row.indices.isEmpty, row.width + additionalWidth > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.indices.append(index)
            row.width += row.indices.count == 1 ? size.width : spacing + size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
