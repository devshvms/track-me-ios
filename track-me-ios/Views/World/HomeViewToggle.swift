import SwiftUI

// TASK-456/461 (1.9.8 spike): the "2026 | 2027" switch at the top centre of Home in both views
// (SCOPE_1.9.8 §6; shvm, 24 Dec: 2026 = Classic, 2027 = Gamified). Instant, no confirmation.

struct HomeViewToggle: View {
    @Binding var selection: HomeViewKind

    static func title(for view: HomeViewKind) -> String {
        switch view {
        case .classic: return "2026"
        case .gamified: return "2027"
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HomeViewKind.allCases, id: \.self) { view in
                let selected = view == selection
                Button {
                    selection = view
                } label: {
                    Text(verbatim: Self.title(for: view))
                        .font(.system(size: 14, weight: selected ? .bold : .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .foregroundStyle(selected ? Color(red: 18 / 255, green: 22 / 255, blue: 28 / 255) : Color(red: 226 / 255, green: 232 / 255, blue: 240 / 255))
                        .background(Capsule().fill(selected ? WorldHudStyle.cyan : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(WorldHudStyle.glass))
        .overlay(Capsule().stroke(WorldHudStyle.hairline, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}
