import SwiftUI

/// TASK-469 / SCOPE_1.9.8 §15: Top-left map status pills (GPS with accuracy, Auto-pause,
/// Hands-free, Offline shield) with the clickable Live chip directly beneath them.
struct ActiveRideMapStatusColumn: View {
    let model: ActiveRideMapStatusModel
    var onTapErrorPill: (() -> Void)? = nil
    var onTapLiveChip: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            StatusPillFlowLayout(spacing: 6) {
                ForEach(model.statusPills, id: \.id) { pill in
                    pillView(pill)
                }
            }

            if let liveChip = model.liveChip {
                if let onTapLiveChip {
                    Button(action: onTapLiveChip) {
                        pillLabel(liveChip)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isButton)
                } else {
                    pillLabel(liveChip)
                }
            }

            if let powerSavePill = model.powerSavePill {
                pillLabel(powerSavePill)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func pillLabel(_ pill: ActiveRideMapStatusModel.Pill) -> some View {
        let base = Label(pill.text, systemImage: pill.systemImage)
            .font(.caption.weight(.bold))
            .foregroundStyle(foregroundColor(for: pill.style))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 30)
            .background(backgroundStyle(for: pill.style), in: Capsule())
            .shadow(color: .black.opacity(0.16), radius: 4, y: 2)

        return Group {
            if let a11y = pill.accessibilityLabel {
                base.accessibilityLabel(a11y)
            } else {
                base
            }
        }
    }

    private func backgroundStyle(for style: ActiveRideMapStatusModel.Style) -> AnyShapeStyle {
        switch style {
        case .neutral: AnyShapeStyle(.regularMaterial)
        case .caution: AnyShapeStyle(BrandColor.warning)
        case .error: AnyShapeStyle(BrandColor.destructive)
        case .highlight: AnyShapeStyle(BrandColor.cyanBright)
        case .success: AnyShapeStyle(BrandColor.success)
        }
    }

    private func foregroundColor(for style: ActiveRideMapStatusModel.Style) -> Color {
        switch style {
        case .neutral: .primary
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
