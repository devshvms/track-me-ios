import SwiftUI
import UIKit

// TASK-458 / SCOPE_1.9.8 §16: the postcard album in the level sheet (`#artboard-Postcards`) and a
// postcard opened full screen with Share and Close (`#artboard-PostcardOpen`). Mirrors Android's
// `PostcardAlbumSection` / `PostcardDetailDialog`.

enum PostcardPalette {
    static let gold = Color(red: 0.918, green: 0.702, blue: 0.031)       // #EAB308
    static let cream = Color(red: 1.0, green: 0.992, blue: 0.965)        // #FFFDF6
    static let ink = Color(red: 0.067, green: 0.094, blue: 0.153)        // #111827
    static let sky = Color(red: 0.749, green: 0.875, blue: 0.957)        // tile placeholder
    static let shareBlue = Color(red: 0.161, green: 0.714, blue: 0.965)  // #29B6F6
}

/// The season's bundled fallback frame, used when a postcard's picture hasn't been drawn yet or
/// the live world isn't available (fallback, Low Power, Reduce Motion).
enum PostcardFallbackPicture {
    static func load(now: Date = .now, region: String? = Locale.current.region?.identifier) async -> UIImage? {
        guard let url = WorldFallbackFrame.url(now: now, region: region) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)?.preparingForDisplay()
        }.value
    }
}

struct PostcardAlbumSection: View {
    let states: [PostcardState]
    let store: PostcardStore
    let fallback: UIImage?
    var refreshToken: Int = 0
    let onSelect: (PostcardState) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(LocalizationHelper.localized("postcardsTitle"))
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Text(Self.countText(unlocked: Postcards.unlockedCount(states), total: states.count))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Text(LocalizationHelper.localized("postcardsAlbumSub"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // 23 tiles: a plain grid (a lazy one draws nothing in renders and saves nothing here).
            VStack(spacing: 10) {
                ForEach(Array(stride(from: 0, to: states.count, by: 3)), id: \.self) { start in
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(states[start..<min(start + 3, states.count)]) { state in
                            PostcardTile(state: state, total: states.count, store: store, fallback: fallback,
                                         refreshToken: refreshToken) {
                                onSelect(state)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(0..<max(0, start + 3 - states.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                    // Every tile in a row takes the tallest one's height, as on the board.
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    static func countText(unlocked: Int, total: Int) -> String {
        let template = WorldStrings.text("world_n_of_total") ?? "%1$@ of %2$@"
        return String(format: template, locale: LocalizationHelper.selectedLocale,
                      arguments: [String(unlocked), String(total)])
    }

    static func minutesToGoText(_ minutes: Int) -> String {
        let template = WorldStrings.text("world_min_to_go") ?? "%1$@ min to go"
        return String(format: template, locale: LocalizationHelper.selectedLocale, arguments: [String(minutes)])
    }
}

private struct PostcardTile: View {
    let state: PostcardState
    let total: Int
    let store: PostcardStore
    let fallback: UIImage?
    let refreshToken: Int
    let onTap: () -> Void

    @State private var picture: UIImage?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if state.unlocked {
            unlocked
        } else {
            locked
        }
    }

    private var unlocked: some View {
        let name = Postcards.name(state.id)
        let label = [name, Postcards.countText(state, total: total),
                     state.seen ? nil : LocalizationHelper.localized("postcardNew")]
            .compactMap { $0 }.joined(separator: ", ")
        return Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                // A square picture: the shape sets the size, the image only fills it.
                Rectangle()
                    .fill(PostcardPalette.sky)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let image = picture ?? fallback {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        Text("\(state.number)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(PostcardPalette.ink)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(PostcardPalette.cream, in: Circle())
                            .padding(6)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                Text(name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PostcardPalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 2)
            }
            .padding(6)
            .background(PostcardPalette.cream, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(state.seen ? Color.clear : PostcardPalette.gold, lineWidth: 2.5)
            )
            .overlay(alignment: .topTrailing) {
                if !state.seen {
                    // The board's "New" tag, centred on the top edge (the spoken label says
                    // "New postcard").
                    Text(LocalizationHelper.localized("postcardsNewTag"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PostcardPalette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(PostcardPalette.gold, in: Capsule())
                        .padding(.trailing, 4)
                        .offset(y: -10)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .task(id: "\(state.id)-\(refreshToken)") {
            let id = state.id
            let store = store
            picture = await Task.detached(priority: .utility) { store.picture(id) }.value
        }
    }

    private var locked: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let content = VStack(spacing: 6) {
            if state.isNext {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: max(0.02, state.progressToNext))
                        .stroke(PostcardPalette.gold, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(state.number)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
                .frame(width: 34, height: 34)
                Text(PostcardAlbumSection.minutesToGoText(state.minutesToGo))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PostcardPalette.gold)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 4)
            } else {
                Image(systemName: "lock")
                    .font(.system(size: 17, weight: .semibold))
                Text("\(state.number)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
            }
        }
        .foregroundStyle(.secondary)
        // The tile's own shape sets its size (close to an unlocked tile's), and a row with an
        // unlocked tile stretches it to match.
        return Rectangle()
            .fill(Color.clear)
            .aspectRatio(0.84, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay { content }
            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(colorScheme == .dark ? 0.6 : 1), in: shape)
            .overlay(
                shape.stroke(state.isNext ? PostcardPalette.gold.opacity(0.7) : Color.secondary.opacity(0.35),
                             style: StrokeStyle(lineWidth: state.isNext ? 1.5 : 1, dash: state.isNext ? [] : [4, 3]))
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.isNext
                ? Postcards.lockedAccessibilityLabel(state) + ", " + PostcardAlbumSection.minutesToGoText(state.minutesToGo)
                : Postcards.lockedAccessibilityLabel(state))
    }
}

/// A postcard opened full screen: the framed card, Share, See all and Close. Opening one marks it
/// seen and sends `postcard_viewed`; sharing sends `postcard_shared` (only `checkpoint_index`).
struct PostcardDetailView: View {
    let state: PostcardState
    let total: Int
    let store: PostcardStore
    let fallback: UIImage?
    /// The latest trip's activity, for "You passed Plains Gate on your walk." on a new postcard.
    var persona: RidePersona?
    var track: (HomeViewTelemetryEvent) -> Void = { TelemetryManager.shared.trackHomeView($0) }
    /// A framed card made ahead (renders and previews, which never run `.task`).
    var preRendered: UIImage? = nil
    /// "See all postcards": opens the album. From the album itself, closing already shows it.
    var onSeeAll: (() -> Void)? = nil
    let onClose: () -> Void

    @State private var rendered: UIImage?
    @State private var sharePayload: ShareSheetPayload?
    /// Captured once on open: marking it seen must not take the "New postcard" pill away.
    @State private var openedAsNew: Bool?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var framed: UIImage? { rendered ?? preRendered }
    private var isNew: Bool { openedAsNew ?? !state.seen }

    var body: some View {
        ZStack {
            Color(red: 0.067, green: 0.086, blue: 0.118).ignoresSafeArea()
            VStack(spacing: 20) {
                HStack {
                    if isNew {
                        Text(LocalizationHelper.localized("postcardNew"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(PostcardPalette.gold)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(PostcardPalette.gold.opacity(0.16), in: Capsule())
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LocalizationHelper.localized("Close"))
                }

                if isNew, let persona {
                    Text(Postcards.passedText(persona: persona, checkpointId: state.id))
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
                Group {
                    if let framed {
                        Image(uiImage: framed)
                            .resizable()
                            .scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 18).fill(PostcardPalette.cream)
                            .aspectRatio(Postcards.framedWidth / Postcards.framedHeight, contentMode: .fit)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 22, y: 12)
                .rotationEffect(.degrees(-2))
                .padding(.horizontal, 12)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    [Postcards.name(state.id), Postcards.line(state.id), Postcards.countText(state, total: total)]
                        .filter { !$0.isEmpty }
                        .joined(separator: ", ")
                )
                .accessibilityAddTraits(.isImage)
                Spacer(minLength: 0)

                Button {
                    guard let framed else { return }
                    track(HomeViewTelemetry.postcardShared(checkpointIndex: state.index))
                    let link: [Any] = URL(string: Postcards.shareLink).map { [$0] } ?? []
                    sharePayload = ShareSheetPayload(activityItems: [framed] + link, artifactKind: "postcard")
                } label: {
                    Label(LocalizationHelper.localized("postcardShare"), systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .foregroundStyle(PostcardPalette.ink)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(PostcardPalette.shareBlue, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(framed == nil)

                Button(action: onSeeAll ?? onClose) {
                    Text(LocalizationHelper.localized("postcardsSeeAll"))
                        .font(.headline)
                        .foregroundStyle(PostcardPalette.shareBlue)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)

                Text(LocalizationHelper.localized("postcardsPrivacy"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .preferredColorScheme(.dark)
        .sheet(item: $sharePayload) { payload in
            ShareSheet(activityItems: payload.activityItems)
        }
        .task(id: state.id) {
            if openedAsNew == nil { openedAsNew = !state.seen }
            track(HomeViewTelemetry.postcardViewed(checkpointIndex: state.index))
            store.markSeen(state.id)
            let picture = store.picture(state.id) ?? fallback
            rendered = PostcardRenderer.render(
                picture: picture,
                title: Postcards.name(state.id),
                countText: Postcards.countText(state, total: total),
                dateText: state.unlockDate.map { Postcards.dateText($0, locale: LocalizationHelper.selectedLocale) },
                line: Postcards.line(state.id),
                maxLineCount: dynamicTypeSize.isAccessibilitySize ? 3 : 2,
                locale: LocalizationHelper.selectedLocale
            )
        }
    }
}
