import SwiftUI

// TASK-456/461 (1.9.8 spike): the "2026 | 2027" switch at the top centre of Home in both views
// (SCOPE_1.9.8 §6; shvm, 24 Dec: 2026 = Classic, 2027 = Gamified). Instant, no confirmation.

struct HomeViewToggle: View {
    @Binding var selection: HomeViewKind
    var usesLightStyle: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    static func title(for view: HomeViewKind) -> String {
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
                        .font(.system(size: 14, weight: selected ? .bold : .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, usesLightStyle ? 20 : 16)
                        .frame(minWidth: usesLightStyle ? 64 : 0, minHeight: usesLightStyle ? 38 : 44)
                        .foregroundStyle(foregroundColor(selected: selected))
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
                }
                .buttonStyle(.plain)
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

    private func foregroundColor(selected: Bool) -> Color {
        if usesLightStyle {
            if colorScheme == .dark {
                return selected ? .white : Color(hex: 0xCBD5E1)
            }
            return selected ? Color(hex: 0x0F172A) : Color(hex: 0x475569)
        }
        return selected
            ? Color(red: 18 / 255, green: 22 / 255, blue: 28 / 255)
            : Color(red: 226 / 255, green: 232 / 255, blue: 240 / 255)
    }
}
