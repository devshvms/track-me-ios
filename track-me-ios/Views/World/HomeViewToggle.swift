import SwiftUI

// TASK-456/461/475: the 📊 | 🌍 switch at the top centre of Home in both views (SCOPE_1.9.8 §6;
// shvm, 2 Jan 2027: 📊 = Classic, 🌍 = Gamified). Instant, no confirmation. VoiceOver still says
// 2026 and 2027.

struct HomeViewToggle: View {
    @Binding var selection: HomeViewKind
    var usesLightStyle: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    /// "2026" at 14 pt bold, the label before the emoji: keeps each pill as wide as it was.
    private static let labelWidth: CGFloat = 37

    static func title(for view: HomeViewKind) -> String {
        switch view {
        case .classic: return "📊"
        case .gamified: return "🌍"
        }
    }

    static func accessibilityTitle(for view: HomeViewKind) -> String {
        switch view {
        case .classic: return "2026"
        case .gamified: return "2027"
        }
    }

    private var trackColor: Color {
        if usesLightStyle {
            return colorScheme == .dark ? Color(hex: 0x1E293B) : Color(hex: 0xE5ECF2)
        }
        return WorldHudStyle.glass
    }

    var body: some View {
        HStack(spacing: usesLightStyle ? 2 : 4) {
            ForEach(HomeViewKind.allCases, id: \.self) { view in
                let selected = view == selection
                Button {
                    selection = view
                } label: {
                    Text(verbatim: Self.title(for: view))
                        .font(.system(size: 18))
                        // Emoji ignore the text colour, so the view that isn't showing is dimmed.
                        .opacity(selected ? 1 : 0.55)
                        .frame(minWidth: Self.labelWidth)
                        .padding(.horizontal, usesLightStyle ? 20 : 16)
                        .frame(minWidth: usesLightStyle ? 64 : 0, minHeight: usesLightStyle ? 38 : 44)
                        .background {
                            if selected {
                                if usesLightStyle {
                                    Capsule()
                                        .fill(colorScheme == .dark ? Color(hex: 0x334155) : Color.white)
                                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                } else {
                                    Capsule().fill(WorldHudStyle.cyan)
                                }
                            }
                        }
                        // The whole pill takes taps; an emoji alone is a smaller target than "2026" was.
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.accessibilityTitle(for: view))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(trackColor))
        .overlay {
            if !usesLightStyle {
                Capsule().stroke(WorldHudStyle.hairline, lineWidth: 1)
            }
        }
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}
