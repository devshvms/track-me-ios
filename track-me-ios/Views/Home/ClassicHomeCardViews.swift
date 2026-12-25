import SwiftUI

/// TASK-470 (SCOPE_1.9.8 §6): Classic Home canvas card views & floating Start dock, mirroring
/// Android #91 (`ClassicThisWeekCard`, `ProgressCard`, `RecentActivityCard`, `ClassicRecapCard`,
/// `LiveRideHomeCard`, `ClassicStartDock`).

struct ClassicThisWeekCard: View {
    let summary: HomeDashboardSummary
    let thisWeek: ClassicHomeCards.ThisWeek
    let hasSampleRide: Bool
    let unit: UnitSystem
    var onTapGoalRing: (() -> Void)? = nil

    private var ringAccessibilityLabel: String {
        LocalizationHelper.formatted(
            "Weekly goal: %1$d of %2$d trips",
            thisWeek.tripsCount,
            thisWeek.goalCount
        )
    }

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizationHelper.localized("This week"))
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(thisWeek.dateRange)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    goalRing
                }

                WeeklyMetricsFlowLayout(horizontalSpacing: 20, verticalSpacing: 10) {
                    metrics
                }

                if summary.displayStreakWeeks > 1 {
                    Text(LocalizationHelper.formatted(
                        "%@-week streak",
                        String(summary.displayStreakWeeks)
                    ))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                if summary.lifetimeActivityCount > 0 {
                    WeeklyDurationChart(buckets: Array(summary.weeklyBuckets.suffix(4)))
                } else {
                    Text(LocalizationHelper.localized(
                        hasSampleRide
                            ? "The sample ride in History is for exploring. Your own rides fill this in."
                            : "Location is requested after Start so TrackMe can record your route."
                    ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private var goalRing: some View {
        let ring = ZStack {
            Circle()
                .stroke(Color(uiColor: .tertiarySystemGroupedBackground), lineWidth: 4.5)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(thisWeek.ringFraction, 0), 1)))
                .stroke(BrandColor.primary, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(thisWeek.ringText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(width: 48, height: 48)

        if let onTapGoalRing {
            Button(action: onTapGoalRing) {
                ring
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ringAccessibilityLabel)
            .accessibilityHint(LocalizationHelper.localized("Weekly goal"))
        } else {
            ring
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ringAccessibilityLabel)
        }
    }

    @ViewBuilder
    private var metrics: some View {
        DashboardMetric(
            value: LocalizationHelper.formatted("%@ activities", thisWeek.trips),
            label: LocalizationHelper.localized("This week")
        )
        DashboardMetric(
            value: thisWeek.moving,
            label: LocalizationHelper.localized("Duration")
        )
        if !summary.currentWeek.distanceByPersona.isEmpty {
            ForEach(summary.currentWeek.distanceByPersona, id: \.persona) { item in
                DashboardMetric(
                    value: UnitFormatter.distance(meters: item.distanceMeters, unit: unit),
                    label: LocalizationHelper.localized(item.persona.displayName)
                )
            }
        } else {
            DashboardMetric(
                value: "\(thisWeek.distance) \(thisWeek.distanceUnit)",
                label: LocalizationHelper.localized("Distance")
            )
        }
    }
}

struct ClassicLevelCard: View {
    let snapshot: GamificationSnapshot
    let level: ClassicHomeCards.Level
    let onOpenProgress: () -> Void

    var body: some View {
        Button(action: onOpenProgress) {
            DashboardCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(BrandColor.primary)
                            .accessibilityHidden(true)
                        Text(GamificationStringsHelper.myProgress)
                            .font(.headline.bold())
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(level.current)
                            .font(.title2.bold())
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        if let nextName = level.next {
                            Text(LocalizationHelper.formatted("Next: %1$@", nextName))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        GeometryReader { proxy in
                            let clamped = min(max(level.fraction, 0), 1)
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color(uiColor: .tertiarySystemGroupedBackground))
                                Capsule()
                                    .fill(BrandColor.primary)
                                    .frame(width: max(clamped > 0 ? 8 : 0, proxy.size.width * CGFloat(clamped)))
                            }
                        }
                        .frame(height: 8)
                        .accessibilityHidden(true)

                        Text(level.minutes)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let milestoneId = snapshot.latestUnlockedMilestoneId,
                       let milestone = GamificationEngine.milestones.first(where: { $0.id == milestoneId }) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GamificationStringsHelper.latestMilestone)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(GamificationStringsHelper.milestoneTitle(activityCount: milestone.activityCount))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(GamificationStringsHelper.viewProgress)
    }
}

struct ClassicLastTripCard: View {
    let recent: HomeRecentActivity
    let routePoints: [HomeDashboardRoutePoint]
    let dateText: String?
    let unit: UnitSystem
    let onOpen: () -> Void
    let onOpenHistory: () -> Void

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(LocalizationHelper.localized("Last trip"))
                    .font(.headline)

                Button(action: onOpen) {
                    HStack(spacing: 14) {
                        DashboardRouteThumbnail(points: routePoints)
                            .frame(width: 88, height: 88)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                LocalizationHelper.localized(recent.persona.displayName),
                                systemImage: recent.persona.systemImage
                            )
                            .font(.subheadline.bold())
                            Text(dateText ?? LocalizationHelper.mediumDateTime(startedAt, includeTime: false))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text(
                                "\(UnitFormatter.distance(meters: recent.distanceMeters, unit: unit))"
                                    + " • \(dashboardDuration(recent.activeDurationMillis))"
                            )
                            .font(.subheadline)
                            Text(movementValue)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(LocalizationHelper.localized("Open activity details"))

                Button(LocalizationHelper.localized("View all history"), action: onOpenHistory)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .frame(minHeight: 44)
            }
        }
    }

    private var startedAt: Date {
        Date(timeIntervalSince1970: TimeInterval(recent.startedAtEpochMillis) / 1_000)
    }

    private var movementValue: String {
        if recent.persona == .walk || recent.persona == .run {
            return UnitFormatter.pace(mps: recent.avgSpeedMps, unit: unit)
        }
        return UnitFormatter.speed(mps: recent.avgSpeedMps, unit: unit)
    }
}

struct ClassicRecapCard: View {
    let onOpenRecap: () -> Void

    var body: some View {
        Button(action: onOpenRecap) {
            HStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(BrandColor.primary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizationHelper.localized("Recap ready"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(LocalizationHelper.localized("Preview and share your trips as a short video"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                BrandColor.primary.opacity(0.12),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(BrandColor.primary.opacity(0.25), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}

struct ClassicLiveRideCard: View {
    let liveRideActive: Bool
    /// TASK-468: the counts while a Live ride is live (`LiveRideHomeCopy.homeCardLine`), as Android's
    /// `LiveRideHomeCard` shows them; nil keeps the subtitle.
    var countsLine: String? = nil
    let onOpenLiveRide: () -> Void

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    LocalizationHelper.localized("Live ride"),
                    systemImage: "antenna.radiowaves.left.and.right"
                )
                .font(.headline.bold())
                .foregroundStyle(BrandColor.primary)

                Text(countsLine ?? LocalizationHelper.localized("Share one link so people can watch or ride along."))
                    .font(countsLine == nil ? .subheadline : .subheadline.weight(.semibold))
                    .foregroundStyle(countsLine == nil ? Color.secondary : BrandColor.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Button(action: onOpenLiveRide) {
                    Text(LocalizationHelper.localized(liveRideActive ? "Manage live ride" : "Go live"))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
            }
        }
    }
}

struct ClassicStartDock: View {
    let selectedPersona: RidePersona
    let onOpenStartSheet: () -> Void
    let onStartImmediately: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpenStartSheet) {
                HStack(spacing: 6) {
                    Image(systemName: selectedPersona.systemImage)
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizationHelper.localized(selectedPersona.displayName))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 48)
                .background(
                    Color(uiColor: .tertiarySystemGroupedBackground),
                    in: Capsule()
                )
            }
            .buttonStyle(.plain)
            .layoutPriority(1)
            .accessibilityLabel(LocalizationHelper.localized(selectedPersona.displayName))
            .accessibilityHint(LocalizationHelper.localized("Change activity"))

            Button(action: onStartImmediately) {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.bold))
                    Text(LocalizationHelper.localized("Start"))
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(BrandColor.onPrimary)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(BrandColor.primaryFill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
    }
}

private struct WeeklyMetricsFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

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
            + verticalSpacing * CGFloat(max(0, rows.count - 1))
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
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + horizontalSpacing
            }
            y += row.height + verticalSpacing
        }
    }

    private func makeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let addWidth = row.indices.isEmpty ? size.width : horizontalSpacing + size.width
            if !row.indices.isEmpty, row.width + addWidth > maxWidth {
                rows.append(row)
                row = Row()
            }
            row.indices.append(index)
            row.width += row.indices.count == 1 ? size.width : horizontalSpacing + size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
