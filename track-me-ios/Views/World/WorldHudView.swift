import SwiftUI

// TASK-456 (1.9.8 spike, draft only): the native hub HUD over the World (SCOPE_1.9.8 §3).
// Top: level chip, weekly ring, gear. Next-checkpoint card, docked at the top. Bottom: History,
// Groups, Start, Live share, Community. Start is today's control, passed in unchanged, so
// recording behaves exactly as it does now. Colours follow the prototype.

struct WorldHudActions {
    var openProgress: () -> Void = {}
    var openWeek: () -> Void = {}
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    var openGroups: () -> Void = {}
    var openLiveShare: () -> Void = {}
    var openCommunity: () -> Void = {}
}

private enum HudColor {
    static let glass = Color(red: 18 / 255, green: 22 / 255, blue: 28 / 255).opacity(0.78)
    static let hairline = Color.white.opacity(0.13)
    static let dim = Color(red: 184 / 255, green: 196 / 255, blue: 208 / 255)
    static let cyan = Color(red: 41 / 255, green: 182 / 255, blue: 246 / 255)
    static let gold = Color(red: 233 / 255, green: 180 / 255, blue: 76 / 255)
    static let toGo = Color(red: 1, green: 227 / 255, blue: 161 / 255)
    static let navy = Color(red: 18 / 255, green: 22 / 255, blue: 28 / 255)
}

struct WorldHudView<StartControl: View>: View {
    let content: WorldHudContent
    var actions = WorldHudActions()
    @ViewBuilder let startControl: () -> StartControl

    var body: some View {
        VStack(spacing: 10) {
            Text(verbatim: "")
                .frame(width: 0, height: 0)
                .accessibilityLabel(content.accessibilitySummary)
                .accessibilitySortPriority(100)
            topRow
            nextCard
            Spacer(minLength: 0)
            bottomRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
    }

    // MARK: Top

    private var topRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: actions.openProgress) {
                HStack(spacing: 10) {
                    LevelAvatar(levelIndex: content.levelIndex, diameter: 42) {
                        Image(systemName: "mountain.2.fill").font(.system(size: 16, weight: .bold))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: content.levelName).font(.system(size: 16, weight: .bold))
                        Text(verbatim: content.levelSubtitle).font(.system(size: 12.5)).foregroundStyle(HudColor.dim)
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                }
                .padding(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 14))
                .background(glass(in: Capsule()))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 0)

            Button(action: actions.openWeek) {
                VStack(spacing: 1) {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.18), lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(Double(content.weekDone) / Double(max(content.weekGoal, 1)), 1)))
                            .stroke(HudColor.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        Text(verbatim: content.weekRingText).font(.system(size: 15, weight: .heavy))
                    }
                    .frame(width: 46, height: 46)
                    Text(verbatim: content.weekLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(HudColor.dim)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 5)
                }
                .frame(width: 74)
                .padding(.vertical, 7)
                .background(glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous)))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)

            Button(action: actions.openSettings) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(glass(in: Circle()))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(content.labels.settings)
        }
    }

    // MARK: Next checkpoint (docked)

    private var nextCard: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: content.nextKicker)
                .font(.system(size: 11, weight: .heavy))
                .tracking(Self.kickerTracking(for: content.nextKicker))
                .foregroundStyle(HudColor.cyan)
            Text(verbatim: content.nextTitle).font(.system(size: 19, weight: .heavy))
            if let detail = content.nextDetail {
                Text(verbatim: detail).font(.system(size: 14, weight: .bold)).foregroundStyle(HudColor.toGo)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(HudColor.gold).frame(width: proxy.size.width * content.segmentFraction)
                }
            }
            .frame(height: 5)
            .padding(.top, 6)
            .accessibilityHidden(true)
            if let cairn = content.cairnLine {
                Text(verbatim: cairn).font(.system(size: 12)).foregroundStyle(HudColor.dim).padding(.top, 4)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16))
        .frame(minWidth: 220, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .background(glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous)))
        .accessibilityElement(children: .combine)
    }

    // MARK: Bottom

    private var bottomRow: some View {
        HStack(alignment: .bottom, spacing: 0) {
            HStack(spacing: 4) {
                hubButton(content.labels.history, icon: "clock.arrow.circlepath", action: actions.openHistory)
                hubButton(content.labels.groups, icon: "person.3.fill", action: actions.openGroups)
            }
            .frame(maxWidth: .infinity)
            startControl()
            HStack(spacing: 4) {
                hubButton(content.labels.liveShare, icon: "dot.radiowaves.left.and.right",
                          badge: content.liveShareBadge, badgeAccessibility: content.liveShareBadgeAccessibility,
                          action: actions.openLiveShare)
                hubButton(content.labels.community, icon: "globe.europe.africa.fill", action: actions.openCommunity)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func hubButton(_ title: String, icon: String, badge: Int? = nil, badgeAccessibility: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .frame(width: 48, height: 48)
                    .background(glass(in: Circle()))
                    .overlay(alignment: .topTrailing) {
                        if let badge {
                            Text(verbatim: "\(badge)")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(HudColor.navy)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 20, minHeight: 20)
                                .background(Capsule().fill(HudColor.gold))
                                .offset(x: 4, y: -4)
                        }
                    }
                Text(verbatim: title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: 72)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(badgeAccessibility ?? "")
        .accessibilityAddTraits(.isButton)
    }

    /// The prototype's letter-spaced kicker suits Latin script only: spacing breaks Devanagari's
    /// joined letters and looks wrong in Japanese and Chinese, so other scripts get none.
    static func kickerTracking(for text: String) -> CGFloat {
        text.unicodeScalars.allSatisfy { $0.value <= 0x024F } ? 1.3 : 0
    }

    private func glass<S: Shape>(in shape: S) -> some View {
        shape.fill(HudColor.glass).overlay(shape.stroke(HudColor.hairline, lineWidth: 1))
    }
}
