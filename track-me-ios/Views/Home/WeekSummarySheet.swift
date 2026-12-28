import SwiftUI

/// The This week sheet (build 142, board `qa/1.9.8/canvas/WeekSheet.jpg`), from both Homes, with
/// Android's `WeekSummarySheet` colours: dark on the 2027 World and on Classic dark, light on
/// Classic light. Each − or + saves the goal at once, as Android's does; Done closes the sheet.
struct WeekSummarySheet: View {
    let model: WeekSheetModel
    let dark: Bool
    let onSelectGoal: (Int) -> Void
    let onDone: () -> Void

    private var palette: Palette { dark ? .dark : .light }

    var body: some View {
        let p = palette
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(LocalizationHelper.localized("This week"))
                    .font(.title2.bold())
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: model.dateRange)
                    .font(.footnote)
                    .foregroundStyle(p.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(p.track, lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: model.ringFraction)
                        .stroke(p.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(verbatim: model.ringText)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(p.primary)
                }
                .frame(width: 80, height: 80)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(LocalizationHelper.formatted("Weekly goal: %1$d of %2$d trips", model.done, model.goal))

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: model.doneTitle)
                        .font(.headline)
                        .foregroundStyle(p.primary)
                    Text(verbatim: model.nudge)
                        .font(.subheadline)
                        .foregroundStyle(p.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 20)

            HStack(spacing: 12) {
                metricTile(value: model.distance, label: LocalizationHelper.localized("Distance"))
                metricTile(value: model.moving, label: LocalizationHelper.localized("Moving time"))
            }
            .padding(.top, 20)

            Rectangle().fill(p.divider).frame(height: 1).padding(.vertical, 20)

            Text(LocalizationHelper.localized("weekSheetGoal"))
                .font(.headline)
                .foregroundStyle(p.primary)
            Text(LocalizationHelper.localized("weekSheetGoalAsk"))
                .font(.footnote)
                .foregroundStyle(p.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            HStack {
                stepperButton(systemName: "minus", label: "weekSheetGoalLess", enabled: model.canLower,
                              id: "week_sheet_goal_less") { onSelectGoal(model.goal - 1) }
                Spacer(minLength: 8)
                Text(verbatim: model.goalValue)
                    .font(.headline)
                    .foregroundStyle(p.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier("week_sheet_goal_value")
                Spacer(minLength: 8)
                stepperButton(systemName: "plus", label: "weekSheetGoalMore", enabled: model.canRaise,
                              id: "week_sheet_goal_more") { onSelectGoal(model.goal + 1) }
            }
            .padding(.horizontal, 6)
            .frame(height: 56)
            .background(p.tile, in: Capsule())
            .padding(.top, 14)

            Text(LocalizationHelper.localized("World: Your weekly goal resets every Monday."))
                .font(.footnote)
                .foregroundStyle(p.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Button(action: onDone) {
                Text(LocalizationHelper.localized("Done"))
                    .font(.subheadline.bold())
                    .foregroundStyle(p.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(p.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("week_sheet_done")
            .padding(.top, 20)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.sheet)
    }

    private func metricTile(value: String, label: String) -> some View {
        let p = palette
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .font(.title2.bold())
                .foregroundStyle(p.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verbatim: label)
                .font(.footnote)
                .foregroundStyle(p.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(p.tile, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func stepperButton(systemName: String, label: String, enabled: Bool, id: String,
                               action: @escaping () -> Void) -> some View {
        let p = palette
        return Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(enabled ? p.primary : p.secondary.opacity(0.45))
                .frame(width: 44, height: 44)
                .background(enabled ? p.stepper : p.stepper.opacity(0.45), in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(LocalizationHelper.localized(label))
        .accessibilityValue(model.goalValue)
        .accessibilityIdentifier(id)
    }

    /// Android's `WeekSummarySheetContent` colours, light and dark.
    private struct Palette {
        let sheet, tile, divider, track, accent, onAccent, primary, secondary, stepper: Color

        static let dark = Palette(
            sheet: Color(hex: 0x131A24), tile: Color(hex: 0x1D2634), divider: Color(hex: 0x243041),
            track: Color(hex: 0x273244), accent: Color(hex: 0x38BDF8), onAccent: Color(hex: 0x0B1220),
            primary: .white, secondary: Color(hex: 0x94A3B8), stepper: Color(hex: 0x2A3547))
        static let light = Palette(
            sheet: .white, tile: Color(hex: 0xF1F5F9), divider: Color(hex: 0xE2E8F0),
            track: Color(hex: 0xDCE4EE), accent: Color(hex: 0x046EB8), onAccent: .white,
            primary: Color(hex: 0x0F172A), secondary: Color(hex: 0x475569), stepper: .white)
    }
}

extension View {
    /// Shows the This week sheet sized to its content, with the drag indicator, over either Home.
    func weekSummarySheet(isPresented: Binding<Bool>, dark: Bool, model: @escaping () -> WeekSheetModel,
                          onSelectGoal: @escaping (Int) -> Void) -> some View {
        modifier(WeekSummarySheetPresenter(isPresented: isPresented, dark: dark, model: model,
                                           onSelectGoal: onSelectGoal))
    }
}

private struct WeekSummarySheetPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let dark: Bool
    let model: () -> WeekSheetModel
    let onSelectGoal: (Int) -> Void
    @State private var height: CGFloat = 560

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            WeekSummarySheet(model: model(), dark: dark, onSelectGoal: onSelectGoal,
                             onDone: { isPresented = false })
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                .presentationDetents([.height(height)])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
                .presentationBackground(dark ? Color(hex: 0x131A24) : .white)
                .environment(\.colorScheme, dark ? .dark : .light)
        }
    }
}
