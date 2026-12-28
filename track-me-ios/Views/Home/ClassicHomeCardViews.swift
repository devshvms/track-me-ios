import SwiftUI

/// TASK-470 (SCOPE_1.9.8 §6 + `#artboard-Main` + Product 10:10): Classic Home card views &
/// floating Start dock, mirroring Android #97 and `qa/1.9.8/canvas/Main.jpg`.

private struct ClassicSurfaceCard<Content: View>: View {
    var cornerRadius: CGFloat = 18
    var padding: EdgeInsets = EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
    @ViewBuilder var content: () -> Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                colorScheme == .dark ? Color(hex: 0x161E29) : Color.white,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08),
                        lineWidth: 1
                    )
            }
    }
}

/// Formatted `This week` streak + nudge line (`STRINGS_1.9.8_CLASSIC_HOME.md`).
private func classicWeekFooterText(streakWeeks: Int, tripsCount: Int, goalCount: Int) -> String? {
    let left = max(0, goalCount - tripsCount)
    let nudge: String = {
        if left == 0 {
            return LocalizationHelper.localized("homeWeekGoalDone")
        } else if left == 1 {
            return LocalizationHelper.localized("homeWeekNudgeOne")
        } else {
            return LocalizationHelper.formatted("homeWeekNudgeOther", left)
        }
    }()
    if streakWeeks > 1 {
        let streak = LocalizationHelper.formatted("%@-week streak", String(streakWeeks))
        return "\(streak) · \(nudge)"
    }
    return tripsCount > 0 ? nudge : nil
}

struct ClassicThisWeekCard: View {
    let summary: HomeDashboardSummary
    let thisWeek: ClassicHomeCards.ThisWeek
    let hasSampleRide: Bool
    let unit: UnitSystem
    var onTapGoalRing: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var ringAccessibilityLabel: String {
        LocalizationHelper.formatted(
            "Weekly goal: %1$d of %2$d trips",
            thisWeek.tripsCount,
            thisWeek.goalCount
        )
    }

    private var tripsLabel: String {
        let template = LocalizationHelper.localized("%1$d trips")
        let stripped = template.replacingOccurrences(of: "%1$d", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? "trips" : stripped
    }

    var body: some View {
        ClassicSurfaceCard(
            cornerRadius: 20,
            padding: EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18)
        ) {
            VStack(alignment: .leading, spacing: 14) {
                // Header row: "This week" left, date range right.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(LocalizationHelper.localized("This week"))
                        .font(.headline.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(thisWeek.dateRange)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                // Ring on the left + 3 inline stats (no 4-week bar chart).
                HStack(alignment: .center, spacing: 16) {
                    goalRing

                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            weekMetric(value: thisWeek.trips, label: tripsLabel)
                            weekMetric(value: thisWeek.moving, label: LocalizationHelper.localized("Moving time"))
                            weekMetric(value: thisWeek.distance, label: thisWeek.distanceUnit)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            weekMetric(value: thisWeek.trips, label: tripsLabel)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            weekMetric(value: thisWeek.moving, label: LocalizationHelper.localized("Moving time"))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            weekMetric(value: thisWeek.distance, label: thisWeek.distanceUnit)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                if let footer = classicWeekFooterText(
                    streakWeeks: summary.displayStreakWeeks,
                    tripsCount: thisWeek.tripsCount,
                    goalCount: thisWeek.goalCount
                ) {
                    Text(footer)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if summary.lifetimeActivityCount == 0 {
                    Text(LocalizationHelper.localized(
                        hasSampleRide
                            ? "The sample ride in History is for exploring. Your own rides fill this in."
                            : "Location is requested after Start so TrackMe can record your route."
                    ))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func weekMetric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.70)
        }
    }

    @ViewBuilder
    private var goalRing: some View {
        let ring = ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 6.5)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(thisWeek.ringFraction, 0), 1)))
                .stroke(Color(hex: 0x0077B6), style: StrokeStyle(lineWidth: 6.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(thisWeek.ringText)
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(width: 66, height: 66)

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
}

struct ClassicLevelCard: View {
    let snapshot: GamificationSnapshot
    let level: ClassicHomeCards.Level
    let onOpenProgress: () -> Void

    var body: some View {
        Button(action: onOpenProgress) {
            ClassicSurfaceCard(
                cornerRadius: 18,
                padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(level.next.map { "\(level.current) → \($0)" } ?? level.current)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 8)
                        Text("\(level.minutes) min")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    GeometryReader { proxy in
                        let clamped = min(max(level.fraction, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(Color(hex: 0x0077B6))
                                .frame(width: max(clamped > 0 ? 8 : 0, proxy.size.width * CGFloat(clamped)))
                        }
                    }
                    .frame(height: 8)
                    .accessibilityHidden(true)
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
    var onOpenHistory: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: onOpen) {
            ClassicSurfaceCard(
                cornerRadius: 18,
                padding: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
            ) {
                HStack(spacing: 12) {
                    ClassicRouteThumbnail(points: routePoints)
                        .frame(width: 54, height: 54)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        let resolvedDate = dateText ?? LocalizationHelper.mediumDateTime(startedAt, includeTime: false)
                        Text("\(LocalizationHelper.localized("Last trip")) · \(resolvedDate)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(
                            "\(LocalizationHelper.localized(recent.persona.displayName))"
                                + " · \(UnitFormatter.distance(meters: recent.distanceMeters, unit: unit))"
                                + " · \(dashboardDuration(recent.activeDurationMillis))"
                        )
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(LocalizationHelper.localized("Open activity details"))
    }

    private var startedAt: Date {
        Date(timeIntervalSince1970: TimeInterval(recent.startedAtEpochMillis) / 1_000)
    }
}

private struct ClassicRouteThumbnail: View {
    let points: [HomeDashboardRoutePoint]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(colorScheme == .dark ? Color(hex: 0x1A2A38) : Color(hex: 0xEAF4FB))

            if points.count >= 2 {
                GeometryReader { proxy in
                    let coords = normalizedPoints(in: proxy.size)
                    Path { path in
                        guard let first = coords.first else { return }
                        path.move(to: first)
                        for pt in coords.dropFirst() {
                            path.addLine(to: pt)
                        }
                    }
                    .stroke(Color(hex: 0x0077B6), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))

                    if let start = coords.first {
                        Circle()
                            .fill(Color(hex: 0x0077B6))
                            .frame(width: 7, height: 7)
                            .position(start)
                    }
                    if let end = coords.last {
                        Circle()
                            .fill(Color(hex: 0x0F172A))
                            .frame(width: 7, height: 7)
                            .position(end)
                    }
                }
                .padding(10)
            } else {
                Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                    .foregroundStyle(Color(hex: 0x0077B6))
            }
        }
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        let minLat = points.map(\.latitude).min() ?? 0
        let maxLat = points.map(\.latitude).max() ?? 0
        let minLng = points.map(\.longitude).min() ?? 0
        let maxLng = points.map(\.longitude).max() ?? 0
        let latSpan = max(maxLat - minLat, 0.00001)
        let lngSpan = max(maxLng - minLng, 0.00001)
        return points.map { pt in
            CGPoint(
                x: CGFloat((pt.longitude - minLng) / lngSpan) * size.width,
                y: CGFloat(1.0 - (pt.latitude - minLat) / latSpan) * size.height
            )
        }
    }
}

struct ClassicRecapCard: View {
    var title: String? = nil
    var subtitle: String? = nil
    let onOpenRecap: () -> Void
    /// The X: Home shows this recap no more (Product 28 Dec, as Android #121). Nil hides it.
    var onClose: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        // Two buttons side by side over one card: the X can't sit inside the open button.
        HStack(spacing: 4) {
            Button(action: onOpenRecap) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color(hex: 0x29B6F6), lineWidth: 2)
                        .frame(width: 26, height: 26)
                        .overlay {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(hex: 0x29B6F6))
                        }
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title ?? LocalizationHelper.localized("Recap ready"))
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle ?? LocalizationHelper.localized("Preview and share your trips as a short video"))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text(LocalizationHelper.localized("classicRecapWatch"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: 0x0A1924))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x29B6F6), in: Capsule())
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .padding(.leading, 16)
                .padding(.trailing, onClose == nil ? 16 : 0)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 6)
                .accessibilityLabel(LocalizationHelper.localized("Close"))
                .accessibilityIdentifier("home_classic_recap_close")
            }
        }
        .background(
            Color(hex: 0x0F172A),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            if colorScheme == .dark {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct ClassicLiveRideCard: View {
    let liveRideActive: Bool
    /// TASK-468: the counts while a Live ride is live (`LiveRideHomeCopy.homeCardLine`), as Android's
    /// `LiveRideHomeCard` shows them; nil keeps the subtitle.
    var countsLine: String? = nil
    let onOpenLiveRide: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ClassicSurfaceCard(
            cornerRadius: 18,
            padding: EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16)
        ) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizationHelper.localized("Live ride"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    // TASK-468: the counts while a Live ride is live, as Android's card shows them.
                    Text(countsLine ?? LocalizationHelper.localized("homeLiveRideBody"))
                        .font(countsLine == nil ? .caption : .caption.weight(.semibold))
                        .foregroundStyle(countsLine == nil ? Color.secondary : BrandColor.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onOpenLiveRide) {
                    HStack(spacing: 6) {
                        Image(systemName: liveRideActive ? "antenna.radiowaves.left.and.right" : "person.wave.2")
                            .font(.system(size: 14, weight: .semibold))
                        Text(LocalizationHelper.localized(liveRideActive ? "Manage live ride" : "Share"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(
                        liveRideActive
                            ? Color(hex: 0x29B6F6)
                            : (colorScheme == .dark ? Color(hex: 0x4ADE80) : Color(hex: 0x15803D))
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        liveRideActive
                            ? Color(hex: 0x10283A)
                            : (colorScheme == .dark ? Color(hex: 0x0D281D) : Color(hex: 0xDCFCE7)),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            liveRideActive ? Color(hex: 0x29B6F6) : Color(hex: 0x16A34A),
                            lineWidth: 1
                        )
                    )
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ClassicStartDock: View {
    let selectedPersona: RidePersona
    let onOpenStartSheet: () -> Void
    let onStartImmediately: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .center) {
            HStack(spacing: 0) {
                HStack {
                    Spacer(minLength: 0)
                    activityChip
                }
                .frame(maxWidth: .infinity)
                .padding(.trailing, 48)

                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: 1)
            }

            Button(action: onStartImmediately) {
                Image(systemName: "play.fill")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: 2)
                    .frame(width: 68, height: 68)
                    .background(Color(hex: 0x0077B6), in: Circle())
                    .shadow(color: Color(hex: 0x0077B6).opacity(0.32), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizationHelper.localized("Start"))
        }
        .frame(maxWidth: .infinity, minHeight: 72)
    }

    private var activityChip: some View {
        Button(action: onOpenStartSheet) {
            HStack(spacing: 4) {
                Image(systemName: selectedPersona.systemImage)
                    .font(.subheadline.weight(.semibold))
                Text(LocalizationHelper.localized(selectedPersona.displayName))
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(
                colorScheme == .dark ? Color(hex: 0x161E29) : Color.white,
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 6, y: 3)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LocalizationHelper.localized(selectedPersona.displayName))
        .accessibilityHint(LocalizationHelper.localized("Change activity"))
    }
}
