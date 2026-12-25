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

/// What History's recap card opens: the period picker, a still summary of the chosen recap and
/// the "Trips included" switches. The animated preview, save and share come in the next slices;
/// the still card is also what Reduce Motion shows (§13 Acceptance).
struct RecapPreviewSheet: View {
    let candidates: [RecapTripCandidate]
    let unit: UnitSystem
    @State var period: RecapPeriod
    @State private var included: Set<UUID> = []
    @Environment(\.dismiss) private var dismiss
    private let now = Date()

    private var selection: RecapSelection? {
        RecapHistoryEntry.selection(period, now: now, candidates: candidates)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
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
                    tripChoices
                }
                .padding()
            }
            .navigationTitle(RecapStrings.text("recapVideoTitle") ?? "Recap video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(LocalizationHelper.localized("Done")) { dismiss() }
                }
            }
            .onAppear { included = RecapHistoryEntry.allIncluded(selection) }
            .onChange(of: period) { _, _ in included = RecapHistoryEntry.allIncluded(selection) }
        }
    }

    @ViewBuilder private var summary: some View {
        if let selection, selection.isEligible {
            let totals = RecapHistoryEntry.summary(selection, included: included)
            let label = RecapHistoryEntry.periodLabel(selection.window)
            let distance = UnitFormatter.distance(meters: totals.totalMeters, unit: unit, decimals: 1)
            VStack(spacing: 8) {
                Text(label).font(.largeTitle.bold())
                Text(distance).font(.title2.monospacedDigit())
                Text(RecapStrings.format("recapOutroTripsCount", totals.tripCount) ?? "\(totals.tripCount) trips")
                    .foregroundStyle(.secondary)
                if totals.omittedTrips > 0 {
                    Text(RecapStrings.format("recapOutroMoreTrips", totals.omittedTrips) ?? "+\(totals.omittedTrips) more trips")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(RecapStrings.format("recapSummaryAccessibility", label, distance, totals.tripCount)
                                ?? "\(label) recap: \(distance) across \(totals.tripCount) trips")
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

    /// One switch per chosen trip, labelled "date · distance". Android shows the place there; the
    /// place lookup joins the preview in the next slice, and the date is its fallback anyway (§13).
    @ViewBuilder private var tripChoices: some View {
        if let selection, selection.isEligible, RecapHistoryEntry.showsTripChoices(selection) {
            VStack(alignment: .leading, spacing: 8) {
                Text(RecapStrings.text("recapTripsIncluded") ?? "Trips included")
                    .font(.subheadline.weight(.semibold))
                ForEach(selection.trips, id: \.candidate.id) { trip in
                    let id = trip.candidate.id
                    Toggle(isOn: Binding(
                        get: { included.contains(id) },
                        set: { on in
                            guard RecapHistoryEntry.canToggle(id, included: included) else { return }
                            if on { included.insert(id) } else { included.remove(id) }
                        })) {
                        Label {
                            Text("\(trip.candidate.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(UnitFormatter.distance(meters: trip.candidate.distanceMeters, unit: unit, decimals: 1))")
                        } icon: {
                            Image(systemName: trip.candidate.persona.systemImage)
                        }
                    }
                    .disabled(!RecapHistoryEntry.canToggle(id, included: included))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("recap_trips_included")
        }
    }
}
