import SwiftUI

/// The "Recap video" card at the top of History (§13), behind `rx_recap`.
struct RecapHistoryCard: View {
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Image(systemName: "film.stack")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(RecapStrings.text("recapVideoTitle") ?? "Recap video")
                        .font(.headline)
                    Text(RecapStrings.text("recapVideoCardSubtitle") ?? "Preview and share your trips as a short video")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("recap_history_card")
    }
}

/// What History's recap card opens: the period picker and a still summary of the chosen recap.
/// The animated preview, save and share come in the next slices; the still card is also what
/// Reduce Motion shows (§13 Acceptance).
struct RecapPreviewSheet: View {
    let candidates: [RecapTripCandidate]
    let unit: UnitSystem
    @State var period: RecapPeriod
    @Environment(\.dismiss) private var dismiss
    private let now = Date()

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                let periods = RecapHistoryEntry.availablePeriods(now: now)
                if periods.count > 1 {
                    Picker("", selection: $period) {
                        ForEach(periods, id: \.self) { option in
                            if let window = RecapWindows.latestReady(option, now: now) {
                                Text(RecapHistoryEntry.periodLabel(window)).tag(option)
                            }
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("recap_period_picker")
                }
                summary
                Spacer()
            }
            .padding()
            .navigationTitle(RecapStrings.text("recapVideoTitle") ?? "Recap video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(LocalizationHelper.localized("Done")) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private var summary: some View {
        if let selection = RecapHistoryEntry.selection(period, now: now, candidates: candidates), selection.isEligible {
            let label = RecapHistoryEntry.periodLabel(selection.window)
            let distance = UnitFormatter.distance(meters: selection.totalMeters, unit: unit, decimals: 1)
            VStack(spacing: 8) {
                Text(label).font(.largeTitle.bold())
                Text(distance).font(.title2.monospacedDigit())
                Text(RecapStrings.format("recapOutroTripsCount", selection.totalTrips) ?? "\(selection.totalTrips) trips")
                    .foregroundStyle(.secondary)
                if selection.omittedTrips > 0 {
                    Text(RecapStrings.format("recapOutroMoreTrips", selection.omittedTrips) ?? "+\(selection.omittedTrips) more trips")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RecapStrings.format("recapSummaryAccessibility", label, distance, selection.totalTrips)
                                ?? "\(label) recap: \(distance) across \(selection.totalTrips) trips")
            .accessibilityIdentifier("recap_summary")
        } else {
            Text(RecapStrings.text("recapEmptyGentle")
                 ?? "Record at least 2 trips and 5 km in this period to create a recap video.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.vertical, 32)
                .accessibilityIdentifier("recap_empty")
        }
    }
}
