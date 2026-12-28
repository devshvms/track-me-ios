import SwiftUI

// TASK-456 (1.9.8 spike, draft only): the Gamified Home HUD over the World, laid out as the
// design canvas's Gamified frame (SCOPE_1.9.8 §3, §6). Top: level badge, the 2026 | 2027 toggle,
// gear. Under it, the recap or a live-ride invitation. The next-checkpoint card. Two floating
// postcards: Last trip (opens History) and This week. Bottom: the activity chip beside Start.
// No navigation bar: Groups, Live share and Community leave Home (§14).
// Start, the chip and the toggle are today's controls, passed in unchanged, so recording behaves
// exactly as it does now. Text the host owns (trips, recap, invitations) arrives formatted.

struct WorldHudActions {
    var openProgress: () -> Void = {}
    var openWeek: () -> Void = {}
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var openTopCard: () -> Void = {}
    var closeTopCard: () -> Void = {}
}

extension WorldHudActions {
    /// Home's wiring, as Android's: the level badge opens the progress collection, the gear
    /// Settings, Last trip History, and This week the This week sheet (build 142, as Android #122).
    /// No visible button is left without a destination.
    static func home(openProgress: @escaping () -> Void, openHistory: @escaping () -> Void,
                     openSettings: @escaping () -> Void, openWeek: @escaping () -> Void,
                     openTopCard: @escaping () -> Void = {}, closeTopCard: @escaping () -> Void = {}) -> WorldHudActions {
        WorldHudActions(openProgress: openProgress, openWeek: openWeek, openSettings: openSettings,
                        openHistory: openHistory, openTopCard: openTopCard, closeTopCard: closeTopCard)
    }
}

/// The Last trip postcard, formatted by the host: "Last trip · Sun", "Walk · 3.2 km".
struct WorldTripPostcard: Equatable {
    let kicker: String
    let title: String
    let accessibilityLabel: String
}

/// The recap card or a live-ride invitation (TASK-465, TASK-468), formatted by its owner.
struct WorldTopCard: Equatable {
    let title: String
    let detail: String
    let actionTitle: String
    let accessibilityLabel: String
    /// The X's label; nil shows no X.
    var closeLabel: String? = nil
}

extension WorldTopCard {
    /// 2027 Home's recap card (Product 28 Dec, as Android's and `Gamified.jpg`): the same words as
    /// Classic Home's recap card, shown only while that recap is new, with an X that closes it
    /// for that recap.
    static func recap(localeCode: String? = nil) -> WorldTopCard {
        let title = LocalizationHelper.localized("Recap ready", localeCode: localeCode)
        let detail = LocalizationHelper.localized("Preview and share your trips as a short video", localeCode: localeCode)
        return WorldTopCard(title: title, detail: detail,
                            actionTitle: LocalizationHelper.localized("classicRecapWatch", localeCode: localeCode),
                            accessibilityLabel: "\(title), \(detail)",
                            closeLabel: LocalizationHelper.localized("Close", localeCode: localeCode))
    }
}

enum WorldHudStyle {
    static let glass = Color(red: 18 / 255, green: 22 / 255, blue: 28 / 255).opacity(0.84)
    static let hairline = Color.white.opacity(0.12)
    static let cyan = Color(red: 41 / 255, green: 182 / 255, blue: 246 / 255)
    static let gold = Color(red: 233 / 255, green: 180 / 255, blue: 76 / 255)
    static let ink = Color(red: 30 / 255, green: 41 / 255, blue: 59 / 255)
    static let inkDim = Color(red: 71 / 255, green: 85 / 255, blue: 105 / 255)
    static let paper = Color(red: 1, green: 253 / 255, blue: 247 / 255)
    static let routeBlue = Color(red: 2 / 255, green: 119 / 255, blue: 182 / 255)
    static let track = Color(red: 58 / 255, green: 65 / 255, blue: 80 / 255)

    /// The prototype's letter-spaced kicker suits Latin script only: spacing breaks Devanagari's
    /// joined letters and looks wrong in Japanese and Chinese, so other scripts get none.
    static func kickerTracking(for text: String) -> CGFloat {
        text.unicodeScalars.allSatisfy { $0.value <= 0x024F } ? 1.3 : 0
    }
}

/// "3D is paused while power saving is on · Show 3D" (Product 28 Dec, as Android #118): Low Power
/// Mode or Reduce Motion keeps the still World, and the rider may turn the 3D World on here.
struct WorldPausedNotice: Equatable {
    var line: String
    var action: String
}

struct WorldHudView<Toggle: View, ActivityChip: View, StartControl: View>: View {
    let content: WorldHudContent
    var lastTrip: WorldTripPostcard?
    /// The This week postcard's lines under its title, formatted by the host ("24.6 km", "1 h 42 moving").
    var weekLines: [String]
    var topCard: WorldTopCard?
    var actions: WorldHudActions
    /// TASK-458: an unopened postcard puts a gold dot on the level badge (the board's), and the
    /// badge then opens it.
    var hasNewPostcard: Bool
    /// TASK-468: a trusted watcher's invitation, shown under the top row while `rx_live_ride` is on
    /// (the host passes nil otherwise). GamifiedLive.jpg.
    var liveInvite: WatcherInboxInvite?
    var onWatchLiveInvite: (WatcherInboxInvite) -> Void
    var pausedNotice: WorldPausedNotice?
    var onShow3D: () -> Void
    let toggle: () -> Toggle
    let activityChip: () -> ActivityChip
    let startControl: () -> StartControl

    init(content: WorldHudContent,
         lastTrip: WorldTripPostcard? = nil,
         weekLines: [String] = [],
         topCard: WorldTopCard? = nil,
         actions: WorldHudActions = WorldHudActions(),
         hasNewPostcard: Bool = false,
         liveInvite: WatcherInboxInvite? = nil,
         onWatchLiveInvite: @escaping (WatcherInboxInvite) -> Void = { _ in },
         pausedNotice: WorldPausedNotice? = nil,
         onShow3D: @escaping () -> Void = {},
         @ViewBuilder toggle: @escaping () -> Toggle,
         @ViewBuilder activityChip: @escaping () -> ActivityChip,
         @ViewBuilder startControl: @escaping () -> StartControl) {
        self.content = content
        self.pausedNotice = pausedNotice
        self.onShow3D = onShow3D
        self.lastTrip = lastTrip
        self.weekLines = weekLines
        self.topCard = topCard
        self.actions = actions
        self.hasNewPostcard = hasNewPostcard
        self.liveInvite = liveInvite
        self.onWatchLiveInvite = onWatchLiveInvite
        self.toggle = toggle
        self.activityChip = activityChip
        self.startControl = startControl
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(verbatim: "")
                .frame(width: 0, height: 0)
                .accessibilityLabel(content.accessibilitySummary)
                .accessibilitySortPriority(100)
            topRow
            if let pausedNotice { pausedNoticeView(pausedNotice) }
            // 12 pt under the top row, the stack's spacing. The HUD's dark scheme darkens the card.
            if let liveInvite {
                LiveRideInviteCard(invite: liveInvite) { onWatchLiveInvite(liveInvite) }
                    .accessibilityIdentifier("world_live_ride_invite_card")
            }
            if let topCard { topCardView(topCard) }
            HStack { nextCard; Spacer(minLength: 0) }
            Spacer(minLength: 0)
            postcards
            bottomRow
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 28)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    // MARK: Top

    private var topRow: some View {
        ZStack {
            toggle()
            HStack {
                Button(action: actions.openProgress) {
                    ZStack {
                        Circle().fill(WorldHudStyle.glass)
                        Circle().stroke(WorldHudStyle.track, lineWidth: 3.5).padding(4)
                        Circle()
                            .trim(from: 0, to: content.levelFraction)
                            .stroke(WorldHudStyle.gold, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .padding(4)
                        Text(verbatim: "\(content.levelIndex + 1)").font(.system(size: 15, weight: .bold))
                    }
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if hasNewPostcard {
                            // Outlined, so it still reads where the gold ring reaches it.
                            Circle()
                                .fill(WorldHudStyle.gold)
                                .frame(width: 10, height: 10)
                                .overlay(Circle().stroke(Color.black.opacity(0.85), lineWidth: 2))
                                .padding(2)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hasNewPostcard
                    ? "\(content.levelName), \(content.levelSubtitle), \(LocalizationHelper.localized("postcardNew"))"
                    : "\(content.levelName), \(content.levelSubtitle)")
                Spacer(minLength: 0)
                Button(action: actions.openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(WorldHudStyle.glass))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(content.labels.settings)
            }
        }
    }

    private func pausedNoticeView(_ notice: WorldPausedNotice) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: notice.line)
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.92))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onShow3D) {
                Text(verbatim: notice.action)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(WorldHudStyle.cyan)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("world_show_3d")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(WorldHudStyle.glass))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("world_paused_notice")
    }

    private func topCardView(_ card: WorldTopCard) -> some View {
        // The open button and the X side by side over one card: the X can't sit inside the button.
        HStack(spacing: 0) {
            Button(action: actions.openTopCard) {
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(WorldHudStyle.cyan)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: card.title).font(.system(size: 14, weight: .bold))
                        Text(verbatim: card.detail).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.75))
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(verbatim: card.actionTitle).font(.system(size: 14, weight: .bold)).foregroundStyle(WorldHudStyle.cyan)
                }
                .padding(.leading, 12)
                .padding(.trailing, card.closeLabel == nil ? 12 : 4)
                .frame(minHeight: 44)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.accessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("world_top_card")

            if let closeLabel = card.closeLabel {
                Button(action: actions.closeTopCard) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 2)
                .accessibilityLabel(closeLabel)
                .accessibilityIdentifier("world_recap_close")
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(WorldHudStyle.glass))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(WorldHudStyle.cyan.opacity(0.45), lineWidth: 1).allowsHitTesting(false))
    }

    // MARK: Next checkpoint (docked until the bridge carries the flag's screen position)

    private var nextCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: content.nextKicker)
                .font(.system(size: 10.5, weight: .heavy))
                .tracking(WorldHudStyle.kickerTracking(for: content.nextKicker))
                .foregroundStyle(WorldHudStyle.routeBlue)
            Text(verbatim: content.nextTitle).font(.system(size: 15, weight: .bold))
            if let detail = content.nextDetail {
                Text(verbatim: detail).font(.system(size: 13))
            }
            if let cairn = content.cairnLine {
                Text(verbatim: cairn).font(.system(size: 12)).foregroundStyle(WorldHudStyle.inkDim)
            }
        }
        .foregroundStyle(WorldHudStyle.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white).shadow(color: .black.opacity(0.3), radius: 8, y: 6))
        .accessibilityElement(children: .combine)
    }

    // MARK: Postcards

    private var postcards: some View {
        HStack(alignment: .top, spacing: 14) {
            if let lastTrip {
                Button(action: actions.openHistory) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(verbatim: lastTrip.kicker).font(.system(size: 11, weight: .semibold)).foregroundStyle(WorldHudStyle.inkDim)
                            Spacer(minLength: 0)
                            Image(systemName: "flag").font(.system(size: 13, weight: .semibold)).foregroundStyle(WorldHudStyle.gold)
                        }
                        RouteSquiggle().stroke(WorldHudStyle.routeBlue, style: StrokeStyle(lineWidth: 3, lineCap: .round)).frame(height: 34)
                        Text(verbatim: lastTrip.title).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .postcard(rotation: -3)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(content.labels.history). \(lastTrip.accessibilityLabel)")
                .accessibilityAddTraits(.isButton)
            } else {
                Spacer().frame(maxWidth: .infinity)
            }
            Button(action: actions.openWeek) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(Color(red: 226 / 255, green: 232 / 255, blue: 240 / 255), lineWidth: 6)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(Double(content.weekDone) / Double(max(content.weekGoal, 1)), 1)))
                            .stroke(WorldHudStyle.routeBlue, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(verbatim: content.weekRingText).font(.system(size: 13, weight: .bold))
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: content.labels.thisWeek).font(.system(size: 14, weight: .bold))
                        ForEach(weekLines, id: \.self) { Text(verbatim: $0).font(.system(size: 12)).foregroundStyle(WorldHudStyle.inkDim) }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .postcard(rotation: 3)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([content.labels.thisWeek, content.weekRingText] + weekLines).joined(separator: ", "))
            .accessibilityAddTraits(.isButton)
        }
        .foregroundStyle(WorldHudStyle.ink)
    }

    // MARK: Bottom: the activity chip beside Start, no navigation bar

    private var bottomRow: some View {
        HStack(spacing: 14) {
            HStack { Spacer(minLength: 0); activityChip().accessibilityHint(content.labels.changeActivity) }
                .frame(maxWidth: .infinity)
            startControl()
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1).accessibilityHidden(true)
        }
    }
}

private struct RouteSquiggle: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: 0.04 * w, y: 0.84 * h))
        p.addCurve(to: CGPoint(x: 0.41 * w, y: 0.47 * h), control1: CGPoint(x: 0.17 * w, y: 0.32 * h), control2: CGPoint(x: 0.27 * w, y: 0.79 * h))
        p.addCurve(to: CGPoint(x: 0.96 * w, y: 0.26 * h), control1: CGPoint(x: 0.55 * w, y: 0.16 * h), control2: CGPoint(x: 0.75 * w, y: 0.1 * h))
        return p
    }
}

private extension View {
    func postcard(rotation: Double) -> some View {
        padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WorldHudStyle.paper)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 10))
            .rotationEffect(.degrees(rotation))
    }
}
