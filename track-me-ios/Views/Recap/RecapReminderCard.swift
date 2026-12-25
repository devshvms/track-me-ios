import SwiftUI

/// TASK-465 (iOS), SCOPE_1.9.8 §13: the "Recap reminders" switch, as Android's Settings shows it:
/// its own "Recap video" group, below the activity reminder and above privacy, only while
/// `rx_recap` is on. On by default (`RecapPreferences`). Turning it off cancels a pending reminder
/// at once, and turning it on schedules the next one.
struct RecapReminderCard: View {
    @AppStorage(RecapPreferences.remindersEnabledKey) private var remindersEnabled = true
    @State private var recapEnabled: Bool

    init(recapEnabled: Bool = FeatureFlagsManager.shared.isEnabled(.rxRecap)) {
        _recapEnabled = State(initialValue: recapEnabled)
    }

    var body: some View {
        Group {
            if recapEnabled {
                VStack(alignment: .leading, spacing: 16) {
                    Text(RecapStrings.text("recapVideoTitle") ?? "Recap video")
                        .font(.headline)
                        .foregroundColor(.primary)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(RecapStrings.text("recapRemindersTitle") ?? "Recap reminders")
                                .font(.subheadline)
                                .foregroundColor(.primary)
                            Text(RecapStrings.text("recapRemindersDescription")
                                 ?? "Notify on Monday mornings, the 1st of each month, and year-end when a recap is ready")
                                .font(.caption)
                                .foregroundColor(.gray)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Toggle("", isOn: $remindersEnabled)
                            .labelsHidden()
                            .tint(BrandColor.primary)
                            .accessibilityLabel(RecapStrings.text("recapRemindersTitle") ?? "Recap reminders")
                            .onChange(of: remindersEnabled) { _, _ in
                                Task { await RecapReminderScheduler.refresh() }
                            }
                    }
                }
                .padding()
                .background(Color(UIColor.secondarySystemGroupedBackground))
                .cornerRadius(16)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)) { _ in
            recapEnabled = FeatureFlagsManager.shared.isEnabled(.rxRecap)
        }
    }
}
