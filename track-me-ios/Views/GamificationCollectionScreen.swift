import SwiftData
import SwiftUI

/// TASK-276: My Progress as a route rather than a dial.
///
/// The radial version encoded progress twice — an arc for progress *within* the level and a ring of
/// six nodes for progress *across* levels — both circular, concentric, and left to the eye to
/// reconcile. A trail collapses that to one reading: where the marker sits is how far you are.
///
/// Two rules shape everything below, and they are the same two the Android screen states.
///
/// **Nothing the rider needs is behind a gesture.** The block under the trail permanently states
/// where they are and what the next level costs. Tapping a waypoint is *supplementary* detail about
/// a level they did not ask about, which is what keeps this compatible with `GAMIFICATION.md`
/// §2.1's ban on gesture-only disclosure.
///
/// **The page does not scroll.** Regions are proportional and the trail shrinks to fit, so landscape
/// and split-screen shorten the climb instead of pushing the milestones off the bottom.
struct GamificationCollectionScreen: View {
    let snapshot: GamificationSnapshot
    var achievements: [GamificationLedger.LevelAchievement] = []
    var imperial: Bool = false
    /// TASK-458 (§16): the world's progress minutes (nil hides the album) and the latest trip's
    /// activity for a new postcard's "You passed … on your walk."
    var worldMinutes: Double? = nil
    var latestPersona: RidePersona? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selected: Int?
    @State private var illustratedTrail = FeatureFlagsManager.shared.isEnabled(.rxProgressTrail)
    @State private var inspectedStage: Int?
    @State private var cardBounds: CGRect?
    @State private var drawn: CGFloat = 0
    @State private var bloomTick: Int = 0
    @State private var dismissTask: Task<Void, Never>?
    /// TASK-422: My Progress → Run / Walk. Empty hides the way in: switch off, or nothing earned.
    @Environment(\.modelContext) private var modelContext
    @State private var runWalkSections: [RunWalkRecords.Section] = []
    @State private var runWalkRides: [String: Ride] = [:]
    @State private var postcardsOn = FeatureFlagsManager.shared.isEnabled(.rxHomeWorld)
    @State private var postcardRefresh = 0
    @State private var openPostcard: PostcardState?
    private static let postcardCatalog: WorldCatalog? = try? WorldCatalog.bundled()
    private let postcardStore = PostcardStore()

    /// `rx_home_world` off means no postcards anywhere (§16).
    private var postcardStates: [PostcardState] {
        _ = postcardRefresh
        guard postcardsOn, let worldMinutes, let catalog = Self.postcardCatalog else { return [] }
        return Postcards.derive(checkpoints: catalog.checkpoints, progressMinutes: worldMinutes,
                                seenIds: postcardStore.seenIds(), unlockDates: postcardStore.unlockDates())
    }
    private var showsAlbum: Bool { postcardsOn && worldMinutes != nil && Self.postcardCatalog != nil }

    private var isDark: Bool { colorScheme == .dark }
    private var levelIndex: Int { GamificationTrail.levelIndex(for: snapshot) }
    private var accent: Color {
        illustratedTrail ? BrandColor.cyanBright : GamificationPalette.accent(levelIndex, dark: isDark)
    }

    var body: some View {
        GeometryReader { proxy in
            let landscape = proxy.size.width > proxy.size.height
            if landscape {
                HStack(spacing: 12) {
                    trail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack {
                        if (illustratedTrail && dynamicTypeSize.isAccessibilitySize) || showsAlbum {
                            ScrollView { landscapeReadout }
                        } else {
                            landscapeReadout
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 12)
            } else if dynamicTypeSize.isAccessibilitySize || showsAlbum {
                // §2.1 bans scrolling so the milestones cannot be pushed off the bottom by a tall
                // trail. At accessibility text sizes the failure runs the other way: the readout
                // grows until the trail is a thumbnail and its own sentences truncate — the page
                // keeps everything on screen by making all of it unreadable. Scrolling is the
                // lesser harm, and only here.
                ScrollView {
                    VStack(spacing: 0) {
                        trail.frame(height: max(proxy.size.height * 0.45, 260))
                            .frame(maxWidth: .infinity)
                        hint
                        readout.padding(.top, 4)
                        milestoneRail.padding(.top, 12)
                        runWalkLink
                        postcardAlbum
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
            } else {
                VStack(spacing: 0) {
                    trail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    hint
                    readout.padding(.top, 4)
                    milestoneRail.padding(.top, 12)
                    runWalkLink
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
        .onAppear(perform: loadRunWalk)
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)) { _ in
            illustratedTrail = FeatureFlagsManager.shared.isEnabled(.rxProgressTrail)
            postcardsOn = FeatureFlagsManager.shared.isEnabled(.rxHomeWorld)
        }
        .onReceive(NotificationCenter.default.publisher(for: PostcardStore.didChangeNotification)) { _ in
            postcardRefresh += 1
        }
        .task(id: postcardsOn) {
            // Only the newest already-unlocked postcard starts as New (as Android #118).
            guard postcardsOn, let worldMinutes, let catalog = Self.postcardCatalog else { return }
            if postcardStore.seedSeenIfNeeded(checkpoints: catalog.checkpoints, progressMinutes: worldMinutes) {
                postcardRefresh += 1
            }
        }
        .fullScreenCover(item: $openPostcard) { card in
            PostcardDetailView(state: card, total: postcardStates.count, store: postcardStore,
                               persona: latestPersona) {
                openPostcard = nil
            }
        }
        .navigationTitle(GamificationStringsHelper.myProgress)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // One entry sequence, played once, then still. §2.1 bans *ambient* animation, not a
            // response. Under Reduce Motion it lands settled rather than animating and being ignored.
            let target = GamificationTrail.markerFraction(snapshot)
            if reduceMotion {
                drawn = target
            } else {
                withAnimation(.easeOut(duration: 0.9)) { drawn = target }
            }
        }
        .trackScreen("gamification_progress")
    }

    // MARK: - Trail

    private var landscapeReadout: some View {
        VStack(spacing: 12) {
            hint
            readout
            milestoneRail
            runWalkLink
            postcardAlbum
        }
    }

    /// TASK-458 (§16, `#artboard-Postcards`): 23 tiles under the readout; the page scrolls while
    /// it shows, as on Android.
    @ViewBuilder
    private var postcardAlbum: some View {
        if showsAlbum {
            let states = postcardStates
            if !states.isEmpty {
                PostcardAlbumSection(states: states, store: postcardStore,
                                     refreshToken: postcardRefresh) { openPostcard = $0 }
                    .padding(.top, 16)
                    .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder
    private var runWalkLink: some View {
        if !runWalkSections.isEmpty {
            NavigationLink {
                RunWalkRecordsView(sections: runWalkSections, rides: runWalkRides)
            } label: {
                Text(RunWalkRecordsView.title).font(.subheadline.weight(.semibold))
            }
            .padding(.top, 8)
        }
    }

    /// On every appear, so a ride deleted or trimmed meanwhile is reflected on return.
    private func loadRunWalk() {
        let loaded = SwiftDataAchievementStore(context: modelContext).runWalkRecords(
            achievements: FeatureFlagsManager.shared.isEnabled(.rxAchievements),
            fastestSplits: FeatureFlagsManager.shared.isEnabled(.rxFastestSplits)
        )
        runWalkSections = loaded.sections
        runWalkRides = loaded.rides
    }

    private var trail: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / GamificationTrail.width,
                            proxy.size.height / GamificationTrail.height)
            let board = CGSize(width: GamificationTrail.width * scale,
                               height: GamificationTrail.height * scale)
            ZStack(alignment: .topLeading) {
                if illustratedTrail {
                    GamificationLandscape(
                        stage: Binding(get: { inspectedStage ?? levelIndex }, set: { inspectedStage = $0 }),
                        currentLevel: levelIndex,
                        dark: isDark,
                        reduceMotion: reduceMotion,
                        cardBounds: selected == nil ? nil : cardBounds
                    )
                    .frame(width: board.width, height: board.height)
                }

                // Touch-aware bloom, behind the trail: a wash of the tapped level's colour
                // spreading from the point that was touched, then gone.
                if let selected, !reduceMotion, !illustratedTrail {
                    bloomWash(levelIndex: selected, scale: scale)
                }

                trailShape(fraction: 1, scale: scale)
                    .stroke(illustratedTrail ? Color(hex: 0x94A3B8) : Color(.separator),
                            style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round, dash: [1 * scale, 11 * scale]))
                    .allowsHitTesting(false)
                trailShape(fraction: illustratedTrail ? GamificationTrail.markerFraction(snapshot) : drawn, scale: scale)
                    .stroke(accent, style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
                    .allowsHitTesting(false)

                ForEach(GamificationTrail.nodes(snapshot), id: \.levelIndex) { node in
                    levelNode(node, scale: scale)
                }
                riderMarker(scale: scale)

                if let selected {
                    levelCard(index: selected, scale: scale, boardWidth: board.width)
                }
            }
            .frame(width: board.width, height: board.height)
            .coordinateSpace(name: "gamificationTrailBoard")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { dismiss() }
        }
    }

    /// The trail as a drawable path, trimmed to `fraction` of its length. Built by walking the same
    /// sampled table the geometry uses, so what is drawn and what is measured cannot disagree.
    ///
    /// `scale` is not optional: the waypoints are placed at `position * scale`, so a path drawn in
    /// the unscaled design box only lines up with them on a screen where the scale happens to be 1.
    /// The Android canvas had exactly this bug and drew the trail at a third of its size.
    private func trailShape(fraction: CGFloat, scale: CGFloat) -> Path {
        Path { path in
            func at(_ t: CGFloat) -> CGPoint {
                let point = GamificationTrail.point(at: t)
                return CGPoint(x: point.x * scale, y: point.y * scale)
            }
            path.move(to: at(0))
            guard fraction > 0 else { return }
            let steps = 220
            for step in 1...steps {
                path.addLine(to: at(fraction * CGFloat(step) / CGFloat(steps)))
            }
        }
    }

    /// The bloom's envelope, driven per frame.
    ///
    /// This has to be a keyframe animation rather than `withAnimation`, and the difference is the
    /// whole bug: `withAnimation { bloom = 1 }` evaluates the body **once**, at the final value, and
    /// animates the resulting view's own animatable properties between the two rendered states. The
    /// alpha here is a *non-monotonic function* of that value — it rises to a peak at 22% and falls
    /// back to zero — so the only frame SwiftUI ever drew was the endpoint, where alpha is 0. The
    /// flash was mathematically invisible. Compose recomposes on every frame and reads the
    /// in-between values, which is why the identical arithmetic works on Android.
    private struct BloomFrame {
        var alpha: Double = 0
        var spread: CGFloat = 0
    }

    /// Matches Android's `BLOOM_*` constants exactly, so the flash has the same weight on both.
    private static let bloomDuration: TimeInterval = 1.5
    private static let bloomPeak: Double = 0.22
    private static let bloomMaxAlpha: Double = 0.5
    private static let bloomStartRadius: CGFloat = 70
    private static let bloomGrowth: CGFloat = 250

    private func bloomWash(levelIndex index: Int, scale: CGFloat) -> some View {
        let origin = GamificationTrail.nodes(snapshot)[index].position
        let tint = GamificationPalette.accent(index, dark: isDark)
        return KeyframeAnimator(initialValue: BloomFrame(), trigger: bloomTick) { frame in
            let reach = max((Self.bloomStartRadius + Self.bloomGrowth * frame.spread) * scale, 1)
            Circle()
                .fill(
                    RadialGradient(
                        // Solid core out to a third of the reach, then a long fade, so it reads as
                        // a wash spreading rather than a hard disc growing. Android's three stops.
                        stops: [
                            .init(color: tint.opacity(frame.alpha), location: 0),
                            .init(color: tint.opacity(frame.alpha * 0.55), location: 0.35),
                            .init(color: .clear, location: 1),
                        ],
                        center: .center, startRadius: 0, endRadius: reach
                    )
                )
                .frame(width: reach * 2, height: reach * 2)
                .position(x: origin.x * scale, y: origin.y * scale)
        } keyframes: { _ in
            KeyframeTrack(\.alpha) {
                LinearKeyframe(Self.bloomMaxAlpha, duration: Self.bloomDuration * Self.bloomPeak)
                LinearKeyframe(0, duration: Self.bloomDuration * (1 - Self.bloomPeak))
            }
            KeyframeTrack(\.spread) {
                // Leaves fast and settles slowly, standing in for Android's (0.2, 0.7, 0.3, 1).
                CubicKeyframe(1, duration: Self.bloomDuration, startVelocity: 2.4, endVelocity: 0.05)
            }
        }
        .allowsHitTesting(false)
    }

    private func levelNode(_ node: GamificationTrail.Node, scale: CGFloat) -> some View {
        let passed = node.state == .passed || node.state == .current
        let size = min(max(26 * scale, 20), 34)
        let nodeAccent = GamificationPalette.accent(node.levelIndex, dark: isDark)
        let level = GamificationEngine.levels[node.levelIndex]
        return Circle()
            .fill(passed ? nodeAccent : Color(.systemBackground))
            .overlay(
                Circle().strokeBorder(
                    selected == node.levelIndex ? nodeAccent : Color(.separator),
                    lineWidth: selected == node.levelIndex ? 2 : 1.5
                )
            )
            .overlay(
                // Centred, so a circular surface cannot clip it the way the radial version's
                // BottomEnd lock and check icons were clipped.
                Text("\(node.levelIndex + 1)")
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(passed ? GamificationPalette.onAccent(dark: isDark) : Color.secondary)
            )
            .frame(width: size, height: size)
            // Both modifiers go *before* `.position`, which expands its subject to fill the parent:
            // a content shape applied after it describes a circle the size of the whole board, and
            // six of those stacked mean whichever is drawn last answers every tap on the trail.
            // The padding buys a 44pt target for a waypoint drawn at 26.
            .padding(max(0, (44 - size) / 2))
            .contentShape(Circle())
            .onTapGesture { select(node.levelIndex) }
            .position(x: node.position.x * scale, y: node.position.y * scale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(GamificationStringsHelper.levelName(forNameKey: level.nameKey)), "
                + GamificationStringsHelper.unlockCriterion(minutes: level.thresholdMinutes)
                + ", " + (passed ? GamificationStringsHelper.unlocked : GamificationStringsHelper.locked)
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { select(node.levelIndex) }
            .accessibilitySortPriority(Double(GamificationEngine.levels.count - node.levelIndex))
    }

    /// Where the rider is on the trail — drawn as a **location puck**, the way a map draws you.
    ///
    /// It used to be a disc carrying the current level's number, and that was the whole of shvm's
    /// 2026-09-13 report: at level 2 a disc reading "2" slid away from waypoint 2 toward waypoint 3,
    /// so the checkpoint itself looked like it was moving, and on reaching level 3 it snapped back
    /// and started again. The geometry was always right — waypoints are fixed and only this
    /// interpolates — but a numbered disc among numbered discs cannot say "this one is you, those
    /// are the stations".
    ///
    /// A halo around a solid dot can: nothing else on the trail is shaped like it, and everyone has
    /// seen it mean "here" on a map. The level number is not lost — it is on the waypoint the rider
    /// has passed, and in this marker's accessibility label. Android's `RiderMarker` is the twin.
    private func riderMarker(scale: CGFloat) -> some View {
        let size = min(max(34 * scale, 26), 42)
        let position = GamificationTrail.markerPosition(snapshot)
        return ZStack {
            // The soft field, the crisp ring, the white collar, the core: a location puck reads as
            // one because of the layering, not because of any single circle.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !illustratedTrail)) { timeline in
                let pulse = (reduceMotion || !illustratedTrail) ? 0
                    : 0.5 + 0.5 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 1.4)
                Circle().fill(accent.opacity(0.20 - 0.08 * pulse))
            }
            Circle().strokeBorder(accent.opacity(0.55), lineWidth: size * 0.05).frame(width: size * 0.72, height: size * 0.72)
            Circle().fill(Color(.systemBackground)).frame(width: size * 0.50, height: size * 0.50)
            Circle().fill(accent).frame(width: size * 0.36, height: size * 0.36)
        }
            .frame(width: size, height: size)
            .padding(max(0, (44 - size) / 2))
            .contentShape(Circle())
            .onTapGesture { select(levelIndex) }
            .position(x: position.x * scale, y: position.y * scale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                LocalizationHelper.localized("You are here") + ", "
                + GamificationStringsHelper.levelName(forNameKey: snapshot.currentLevelNameKey) + ", "
                + GamificationStringsHelper.activeMinutes(snapshot.currentMinutes)
            )
            .accessibilitySortPriority(Double(GamificationEngine.levels.count + 1))
    }

    /// Detail for a tapped level, anchored in the column the serpentine path leaves empty.
    ///
    /// Split into small sub-views deliberately: SwiftUI's type checker gave up on the single
    /// expression this started as, which is a real constraint on how much can live in one `body`.
    private func levelCard(index: Int, scale: CGFloat, boardWidth: CGFloat) -> some View {
        let node = GamificationTrail.nodes(snapshot)[index]
        let cardWidth: CGFloat = max(boardWidth * 0.58, 150)
        let rawX: CGFloat = node.cardOnRight
            ? node.position.x * scale + 18
            : node.position.x * scale - 18 - cardWidth
        let clampedX: CGFloat = min(max(rawX, 0), max(boardWidth - cardWidth, 0))
        let y: CGFloat = max(node.position.y * scale - 46, 0) + 40
        return cardBody(index: index)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(width: cardWidth, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13))
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .named("gamificationTrailBoard"))
            } action: { bounds in
                if illustratedTrail { cardBounds = bounds }
            }
            .position(x: clampedX + cardWidth / 2, y: y)
    }

    @ViewBuilder
    private func cardBody(index: Int) -> some View {
        let level = GamificationEngine.levels[index]
        let achievement: GamificationLedger.LevelAchievement? =
            achievements.indices.contains(index) ? achievements[index] : nil
        VStack(alignment: .leading, spacing: 3) {
            Text(GamificationStringsHelper.levelName(forNameKey: level.nameKey))
                .font(.subheadline.weight(.semibold))
            Text(metaLine(index: index, level: level, achievement: achievement))
                .font(.caption2)
                .foregroundStyle(.secondary)
            // Only for levels already reached: an unreached level has no history to describe, and
            // inventing a projection would be a forecast, not a fact.
            if let achievement, achievement.achievedAtEpochMillis != nil {
                ForEach(achievement.personaSplit, id: \.personaRaw) { part in
                    personaRow(part)
                }
            }
        }
    }

    @ViewBuilder
    private func personaRow(_ part: GamificationLedger.PersonaContribution) -> some View {
        // `displayName` is an English lookup key, not display text — every other call site in the
        // app wraps it, and this one rendered "Walk" beside a French date until it did too.
        let name = RidePersona(rawValue: part.personaRaw)
            .map { LocalizationHelper.localized($0.displayName) } ?? part.personaRaw
        let distance = UnitFormatter.distance(meters: part.distanceMeters,
                                              unit: imperial ? .imperial : .metric, decimals: 1)
        let time = Self.duration(part.activeDurationMillis)
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption2.weight(.semibold))
            Text("\(distance) · \(time)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func metaLine(index: Int, level: GamificationLevelDefinition,
                          achievement: GamificationLedger.LevelAchievement?) -> String {
        if let millis = achievement?.achievedAtEpochMillis {
            let date = Date(timeIntervalSince1970: Double(millis) / 1000)
            let text = LocalizationHelper.mediumDateTime(date, includeTime: false)
            return index == 0
                ? LocalizationHelper.formatted("Joined %@", text)
                : LocalizationHelper.formatted("Reached %@", text)
        }
        let toGo = max(0, level.thresholdMinutes - snapshot.currentMinutes)
        return LocalizationHelper.formatted("%@ min · %@ to go",
                                            String(level.thresholdMinutes), String(toGo))
    }

    /// "128m" beside "93.4 km" reads as 128 metres. It meant 128 minutes.
    static func duration(_ millis: Int64) -> String {
        let totalMinutes = max(0, millis / 60_000)
        let hours = totalMinutes / 60, minutes = totalMinutes % 60
        if hours <= 0 { return "\(totalMinutes) min" }
        return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
    }

    // MARK: - Permanent readout

    private var hint: some View {
        Text(selected == nil ? LocalizationHelper.localized("Tap a level for details") : " ")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 6)
    }

    private var readout: some View {
        let next = GamificationEngine.levels.indices.contains(levelIndex + 1)
            ? GamificationEngine.levels[levelIndex + 1] : nil
        return VStack(alignment: .leading, spacing: 2) {
            Text(GamificationStringsHelper.levelName(forNameKey: snapshot.currentLevelNameKey))
                .font(.title2.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(GamificationStringsHelper.activeMinutes(snapshot.currentMinutes))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let next {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(LocalizationHelper.localized("Next")) · "
                         + GamificationStringsHelper.levelName(forNameKey: next.nameKey))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    // The figure is tinted with the accent of the level being chased, so the number
                    // and the colour it buys are the same fact.
                    // The figure is tinted with the accent of the level being chased, so the number
                    // and the colour it buys are the same fact. Located by searching the localized
                    // sentence for the substring that was substituted rather than by concatenation:
                    // every locale puts the number somewhere different, and Japanese puts it last.
                    remainingSentence(next: next)
                        .font(.callout.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func remainingSentence(next: GamificationLevelDefinition) -> Text {
        let remaining = String(max(0, next.thresholdMinutes - snapshot.currentMinutes))
        let sentence = LocalizationHelper.formatted("%@ min of tracking to go", remaining)
        let highlight = GamificationPalette.accent(levelIndex + 1, dark: isDark)
        guard let range = sentence.range(of: remaining) else {
            return Text(sentence)
        }
        return Text(sentence[sentence.startIndex..<range.lowerBound])
            + Text(remaining).foregroundColor(highlight).fontWeight(.bold)
            + Text(sentence[range.upperBound...])
    }

    private var railHeading: some View {
        Text(LocalizationHelper.localized("Activities"))
            .font(.caption2).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private var railCount: some View {
        Text(LocalizationHelper.formatted("%@ recorded", String(snapshot.currentActivityCount)))
            .font(.caption.weight(.semibold))
    }

    /// Milestones count *activities*; the trail counts *minutes*. Two axes, so two instruments —
    /// putting both on one path would imply they advance together, and they do not.
    private var milestoneRail: some View {
        VStack(spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    railHeading
                    Spacer()
                    railCount
                }
                VStack(alignment: .leading, spacing: 2) {
                    railHeading
                    railCount
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 5) {
                ForEach(GamificationEngine.milestones, id: \.id) { milestone in
                    let unlocked = snapshot.unlockedMilestoneIds.contains(milestone.id)
                    let isNext = !unlocked && GamificationEngine.milestones
                        .first { !snapshot.unlockedMilestoneIds.contains($0.id) }?.id == milestone.id
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(unlocked ? accent : (isNext ? accent.opacity(0.32) : Color(.separator)))
                            .frame(height: 5)
                        Text(milestone.activityCount >= 1_000
                             ? "\(milestone.activityCount / 1_000)K" : "\(milestone.activityCount)")
                            .font(.system(size: 9))
                            .foregroundStyle(unlocked ? Color.primary : Color.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(
                        GamificationStringsHelper.milestoneTitle(activityCount: milestone.activityCount)
                        + ", " + (unlocked ? GamificationStringsHelper.unlocked : GamificationStringsHelper.locked)
                    )
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Selection

    private func select(_ index: Int) {
        selected = index
        if illustratedTrail { inspectedStage = index }
        dismissTask?.cancel()
        // Restarts the wash even when the rider taps a second waypoint without the first card
        // closing, which is the case a plain `onAppear` animation would miss.
        bloomTick += 1
        // The card dismisses itself. A rider who taps a level to satisfy a passing curiosity should
        // not have to tidy up after it, and leaving it open would obscure the trail it describes.
        dismissTask = Task {
            try? await Task.sleep(nanoseconds: 4_200_000_000)
            if !Task.isCancelled { await MainActor.run { dismiss() } }
        }
    }

    private func dismiss() {
        dismissTask?.cancel()
        selected = nil
    }
}


private struct GamificationLandscape: View {
    @Binding var stage: Int
    let currentLevel: Int
    let dark: Bool
    let reduceMotion: Bool
    let cardBounds: CGRect?

    private static let stages = [
        "progress_trail_starter_town",
        "progress_trail_moving_river_bridge",
        "progress_trail_regular_hills",
        "progress_trail_explorer_mountains",
        "progress_trail_enduring_desert",
        "progress_trail_pathfinder_harbour"
    ]

    var body: some View {
        ZStack(alignment: .top) {
            dark ? BrandColor.navy900 : Color(hex: 0xF8FAFC)
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                let offset = reduceMotion ? 0 : 7 * cos(timeline.date.timeIntervalSinceReferenceDate * .pi / 6)
                cloud.offset(x: offset).padding(.top, 20)
            }
            .allowsHitTesting(false)

            TabView(selection: $stage) {
                ForEach(Self.stages.indices, id: \.self) { index in
                    GeometryReader { viewport in
                        Image(Self.stages[index])
                            .resizable()
                            .scaledToFit()
                            .saturation(index > currentLevel ? 0.35 : 1)
                            .colorMultiply(index > currentLevel ? Color(white: 0.7) : .white)
                            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .bottom)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .mask {
                if let cardBounds {
                    // Remove landmarks near the open card while leaving the path and sky intact.
                    Canvas { context, size in
                        var visible = Path(CGRect(origin: .zero, size: size))
                        visible.addRect(cardBounds.insetBy(dx: -24, dy: -24))
                        context.fill(visible, with: .color(.white), style: FillStyle(eoFill: true))
                    }
                } else {
                    Rectangle()
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityHidden(true)
    }

    private var cloud: some View {
        let color = dark ? Color(hex: 0x94A3B8).opacity(0.23) : Color(hex: 0xE2E8F0)
        return ZStack {
            Capsule().fill(color).frame(width: 52, height: 10).offset(y: 4)
            Capsule().fill(color).frame(width: 29, height: 13).offset(y: -4)
        }
    }
}
