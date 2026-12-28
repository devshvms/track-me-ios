import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Shared with Community (TASK-232) so its list is *this* card rather than a second one that
/// drifts from it. Still a projection: `propertiesToFetch` keeps route points out of the fetch.
struct HistoryRideSummary: Identifiable, Hashable {
    let id: UUID
    let startTime: Date
    let endTime: Date?
    let isSynced: Bool
    let pendingDelete: Bool
    let title: String?
    let persona: RidePersona
    let isSample: Bool
    let distanceMeters: Double
    let movingDurationMillis: Int64?
    let avgSpeedMps: Double
    let pointCount: Int
    /// TASK-232: recorded during a group session, and how many rode. A count, never names.
    let wasGroupRide: Bool
    let groupRiderCount: Int?
    let isBroadcasted: Bool
    let liveShareMode: String?
    /// TASK-246: the card's route shape, on the row. Still no fetch of `points`.
    let routePolyline: String?

    init(join: JoinedActivity) {
        let first = join.legs[0]
        id = first.id
        startTime = first.startTime
        endTime = join.legs.last?.endTime
        isSynced = join.legs.allSatisfy(\.isSynced)
        pendingDelete = false
        title = JoinText.joined
        persona = first.ridePersona
        isSample = false
        distanceMeters = join.meters
        let duration = join.legs.reduce(Int64(0)) { $0 + $1.aggregateSnapshot.movingDurationMillis }
        movingDurationMillis = duration
        avgSpeedMps = duration > 0 ? join.meters * 1000 / Double(duration) : 0
        pointCount = join.legs.reduce(0) { $0 + $1.aggregateSnapshot.pointCount }
        wasGroupRide = false
        groupRiderCount = nil
        isBroadcasted = false
        liveShareMode = nil
        routePolyline = nil
    }

    init(ride: Ride) {
        id = ride.id
        startTime = ride.startTime
        endTime = ride.endTime
        isSynced = ride.isSynced
        pendingDelete = ride.pendingDelete
        title = ride.title
        persona = ride.ridePersona
        isSample = ride.isSample
        distanceMeters = max(0, ride.distanceMeters ?? 0)
        movingDurationMillis = ride.movingDurationMillis.map { max(0, $0) }
        avgSpeedMps = max(0, ride.avgSpeedMps ?? 0)
        pointCount = max(0, ride.pointCount ?? 0)
        wasGroupRide = ride.wasGroupRide
        groupRiderCount = ride.groupRiderCount.flatMap { $0 > 0 ? $0 : nil }
        isBroadcasted = ride.isBroadcasted
        liveShareMode = ride.liveShareMode
        routePolyline = ride.routePolyline
    }
}

private enum HistoryDateRange: Hashable {
    case any, thisMonth, last3Months, thisYear, custom
}

struct HistoryView: View {
    var scrollToTopRequest: Int = 0
    /// TASK-226: bumped when the rider double-taps this tab. Pops back to the list.
    var popToRootRequest: Int = 0
    /// Set when 2027 Home opens History full screen (no tab bar): a back arrow closes it.
    var onBack: (() -> Void)? = nil
    /// 2027 Home's recap card opens History full screen with the recap sheet on this period, once.
    var openRecapOnAppear: RecapPeriod? = nil
    @State private var openedRecapOnAppear = false
    @State private var navigationPath: [UUID] = []
    @State private var searchExpanded = false
    @FocusState private var searchFieldFocused: Bool
    @State private var summaries: [HistoryRideSummary] = []
    @State private var showFileImporter = false
    /// TASK-275: shown when an import is refused as a duplicate. Silence would read as a no-op.
    @State private var importMessage: String?
    @State private var showCustomRange = false
    @State private var searchText = ""
    @State private var selectedPersonas = Set(RidePersona.allCases)
    @State private var dateRange: HistoryDateRange = .any
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var customEnd = Date()
    @State private var selectedDistanceThresholdKm: Double = 0
    @State private var filterRevision = 0
    /// SCOPE_1.8.9 Part 2. Off by default: History is scanned far more often than it is shared, and a
    /// list that is always in selection mode costs every rider a tap to open a ride.
    @State private var joined = [UUID: JoinedActivity]()
    @State private var preview: JoinedActivity?
    @State private var candidate: JoinedActivity?
    @State private var selecting = false
    @State private var selection: [UUID] = []
    @State private var selectedRides: [Ride] = []
    @State private var recapEnabled = FeatureFlagsManager.shared.isEnabled(.rxRecap)
    @State private var showRecap = false
    @State private var recapPeriod: RecapPeriod = RecapHistoryEntry.openingPeriod
    @Bindable private var recapOpen = RecapOpenRequest.shared
    @State private var selectionMessage: String?
    @State private var showDeleteSelectionConfirm = false
    @State private var isDeletingSelection = false
    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var unitSettings = UnitSettings.shared

    private var filteredSummaries: [HistoryRideSummary] {
        summaries.filter { summary in
            selectedPersonas.contains(summary.persona)
                && matchesSearch(summary.title ?? "")
                && matchesDate(summary.startTime)
                && summary.distanceMeters / 1000 >= selectedDistanceThresholdKm
        }
    }

    private var groupedSummaries: [DateBucket: [HistoryRideSummary]] {
        Dictionary(grouping: filteredSummaries) { LocalizationHelper.bucket(for: $0.startTime) }
    }

    /// The recap covers the period's own trips in History, whatever the list's filters show (§13).
    private var recapCandidates: [RecapTripCandidate] {
        summaries.compactMap {
            RecapHistoryEntry.candidate(id: $0.id, startedAt: $0.startTime, distanceMeters: $0.distanceMeters,
                                        persona: $0.persona, averageSpeedMps: $0.avgSpeedMps,
                                        isSample: $0.isSample, pendingDelete: $0.pendingDelete)
        }
    }

    /// A recap trip's points, oldest first: a joined activity's legs in order, else the ride's own.
    private func recapPoints(_ id: UUID) -> [GPSPoint] {
        if let group = joined[id] { return group.legs.flatMap { ExportTemplateBuilder.sortedPoints($0) } }
        var descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return ((try? modelContext.fetch(descriptor)) ?? []).first.map { ExportTemplateBuilder.sortedPoints($0) } ?? []
    }

    private var hasActiveFilters: Bool {
        !searchText.isEmpty
            || selectedPersonas.count != RidePersona.allCases.count
            || dateRange != .any
            || selectedDistanceThresholdKm > 0
    }

    var body: some View {
        let distanceOptions: [(label: String, minKm: Double)] = [
            (LocalizationHelper.localized("Any Distance"), 0),
            (unitSettings.unit == .imperial ? "> 3 mi" : "> 5 km", 5),
            (unitSettings.unit == .imperial ? "> 12 mi" : "> 20 km", 20),
            (unitSettings.unit == .imperial ? "> 31 mi" : "> 50 km", 50)
        ]

        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                // TASK-243, Android parity. Search collapses to an icon in the filter row and
                // expands to a full field only while in use: a permanently open text field spent a
                // whole row of the list on a control that is empty almost always, and History is
                // scanned far more often than it is searched. Expanded state is held open by a
                // non-empty query so the field cannot collapse while it is still filtering.
                if searchExpanded || !searchText.isEmpty {
                    HStack(spacing: 8) {
                        TextField(LocalizationHelper.localized("Search rides"), text: $searchText)
                            .textFieldStyle(.roundedBorder)
                            .focused($searchFieldFocused)
                        Button {
                            searchText = ""
                            searchExpanded = false
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(LocalizationHelper.localized("Close"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    // Opening without the caret in the field would make the tap feel inert.
                    .onAppear { searchFieldFocused = true }
                }

                HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        personaMenu
                        dateRangeMenu
                        ForEach(distanceOptions, id: \.minKm) { option in
                            FilterChipView(
                                title: option.label,
                                isSelected: selectedDistanceThresholdKm == option.minKm
                            ) { selectedDistanceThresholdKm = option.minKm }
                        }
                        if hasActiveFilters {
                            Button(LocalizationHelper.localized("Reset"), action: resetFilters)
                                .buttonStyle(.bordered)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                // Pinned outside the horizontal scroll so it never scrolls out of reach the way it
                // would as just another chip.
                if !(searchExpanded || !searchText.isEmpty) {
                    Button { searchExpanded = true } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .padding(.trailing, 16)
                    .accessibilityLabel(LocalizationHelper.localized("Search rides"))
                }
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground))

                List {
                    ForEach(DateBucket.allCases, id: \.self) { bucket in
                        if let bucketSummaries = groupedSummaries[bucket], !bucketSummaries.isEmpty {
                            Section {
                                ForEach(bucketSummaries) { summary in
                                    HStack(spacing: 8) {
                                        if selecting {
                                            // A button rather than a NavigationLink: in selection mode
                                            // a tap must choose the ride, not leave the screen.
                                            Button { toggle(summary.id) } label: {
                                                HStack(spacing: 10) {
                                                    Image(systemName: selection.contains(summary.id) ? "checkmark.circle.fill" : "circle")
                                                        .foregroundStyle(selection.contains(summary.id) ? BrandColor.primary : .secondary)
                                                        .imageScale(.large)
                                                    CompactRideSummaryRow(summary: summary)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(joined[summary.id] != nil)
                                            .accessibilityAddTraits(selection.contains(summary.id) ? [.isSelected] : [])
                                        } else {
                                        NavigationLink(value: summary.id) {
                                            CompactRideSummaryRow(summary: summary)
                                        }
                                        }
                                        if summary.isSample && !selecting {
                                            Button(role: .destructive) { deleteSampleRide(id: summary.id) } label: {
                                                Image(systemName: "trash").frame(width: 44, height: 44)
                                            }
                                            .buttonStyle(.borderless)
                                            .accessibilityLabel(LocalizationHelper.localized("Delete Ride"))
                                        }
                                    }
                                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                }
                            } header: {
                                HStack {
                                    Text(bucket.localizedTitle()).font(.footnote.weight(.semibold))
                                    Spacer()
                                    Text(LocalizationHelper.formatted(
                                        "%d rides • %@",
                                        bucketSummaries.count,
                                        HistoryMetricFormat.km(bucketSummaries.reduce(0) { $0 + $1.distanceMeters / 1000 })
                                    ))
                                    .font(.caption2)
                                }
                                .textCase(nil)
                            }
                        }
                    }
                }
                .id(scrollToTopRequest &+ filterRevision)
                .listStyle(.insetGrouped)
                .overlay {
                    if filteredSummaries.isEmpty {
                        ContentUnavailableView(
                            hasActiveFilters ? LocalizationHelper.localized("No rides match these filters.") : LocalizationHelper.localized("No rides recorded yet."),
                            systemImage: "bicycle",
                            description: hasActiveFilters ? Text(LocalizationHelper.localized("Reset")) : nil
                        )
                    }
                }
            }
            .navigationDestination(for: UUID.self) { rideId in
                detail(for: rideId)
            }
            .navigationTitle(LocalizationHelper.localized("History"))
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: onBack) { Image(systemName: "chevron.backward") }
                            .accessibilityLabel(LocalizationHelper.localized("Back"))
                    }
                }
                // Past recaps: a film icon, no banner in the list (Product 28 Dec, as Android #121).
                if RecapHistoryEntry.showsCard(flagOn: recapEnabled, selecting: selecting,
                                               hasTrips: !filteredSummaries.isEmpty) {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            TelemetryManager.shared.trackRecap(
                                RecapTelemetry.opened(RecapHistoryEntry.openingPeriod, source: .history))
                            recapPeriod = RecapHistoryEntry.openingPeriod
                            showRecap = true
                        } label: {
                            Image(systemName: "film")
                        }
                        .accessibilityLabel(RecapStrings.text("recapVideoTitle") ?? "Recap video")
                        .accessibilityIdentifier("history_recap_button")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showFileImporter = true } label: { Image(systemName: "square.and.arrow.down") }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(LocalizationHelper.localized(selecting ? "Cancel" : "Select rides")) {
                        selecting.toggle()
                        selection.removeAll()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { selectionBar }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.xml, .init(filenameExtension: "gpx")!]) { result in
                if case .success(let url) = result { importGPX(from: url) }
            }
            // TASK-275: a refused import must say so. Dropping the file silently is
            // indistinguishable from the picker having failed.
            .alert(
                importMessage ?? "",
                isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })
            ) {
                Button(LocalizationHelper.localized("OK"), role: .cancel) { importMessage = nil }
            }
            .onAppear { loadSummaries() }
            .onReceive(NotificationCenter.default.publisher(for: .rideJoinsChanged)) { _ in
                loadSummaries()
                selection.removeAll()
                preview = nil
            }
            .onChange(of: selection) { _, ids in
                candidate = nil
                guard RideJoins.enabled, ids.count >= 2 else { return }
                let wanted = Set(ids)
                let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { wanted.contains($0.id) })
                if let rides = try? modelContext.fetch(descriptor), rides.count == ids.count {
                    candidate = JoinedActivity.preview(rides)
                }
            }
            .sheet(item: $preview) { activity in
                NavigationStack {
                    JoinedRideView(activity: activity, preview: true) {
                        try RideJoins.join(Set(activity.legs.map(\.id)), in: modelContext.container)
                        preview = nil
                        selecting = false
                        selection.removeAll()
                        loadSummaries()
                    }
                }
            }
            .onChange(of: searchText) { _, _ in filterRevision += 1 }
            .onChange(of: selectedPersonas) { _, _ in filterRevision += 1 }
            .onChange(of: dateRange) { _, _ in filterRevision += 1 }
            .onChange(of: selectedDistanceThresholdKm) { _, _ in filterRevision += 1 }
        }
        // TASK-226: double-tapping the tab returns to the list. `removeAll` rather than a fresh
        // stack identity, so the search text, the filters and the scroll position all survive —
        // popping is not the same thing as starting over.
        .onChange(of: popToRootRequest) { _, _ in navigationPath.removeAll() }
        .trackScreen("history")
        .alert(
            LocalizationHelper.localized("Delete Ride"),
            isPresented: $showDeleteSelectionConfirm
        ) {
            Button(LocalizationHelper.localized("Cancel"), role: .cancel) {}
            Button(LocalizationHelper.localized("Delete"), role: .destructive) { deleteSelectedRides() }
        } message: {
            // One ride is the ordinary case for delete — the button enables at one — so the plural
            // string cannot be the only one. "Delete 1 rides?" is the same defect as the "1 states"
            // this release already fixed once.
            Text(selection.count == 1
                 ? LocalizationHelper.localized("Are you sure you want to delete this ride? This action cannot be undone.")
                 : LocalizationHelper.formatted("Delete %d rides? This cannot be undone.", selection.count))
        }
        .sheet(isPresented: $showRecap) {
            RecapPreviewSheet(candidates: recapCandidates, unit: unitSettings.unit, points: recapPoints,
                              period: recapPeriod)
        }
        .onChange(of: recapOpen.pendingPeriod, initial: true) { _, _ in
            guard let requested = recapOpen.consume(), recapEnabled else { return }
            recapPeriod = RecapOpenRequest.openingPeriod(requested: requested, now: Date())
            showRecap = true
        }
        .task {
            guard let requested = openRecapOnAppear, !openedRecapOnAppear, recapEnabled else { return }
            openedRecapOnAppear = true
            recapPeriod = RecapOpenRequest.openingPeriod(requested: requested, now: Date())
            showRecap = true
        }
        .onReceive(NotificationCenter.default.publisher(for: FeatureFlagsManager.didChangeNotification)) { _ in
            recapEnabled = FeatureFlagsManager.shared.isEnabled(.rxRecap)
            // Gemini's #63 review, as Android's HistoryScreen: the flag turning off closes an open sheet.
            if !recapEnabled { showRecap = false }
        }
        .sheet(isPresented: Binding(get: { !selectedRides.isEmpty }, set: { if !$0 { selectedRides = [] } })) {
            AggregateExportView(rides: selectedRides) {
                selectedRides = []
                selecting = false
                selection.removeAll()
            }
        }
        .sheet(isPresented: $showCustomRange) {
            NavigationStack {
                Form {
                    DatePicker(LocalizationHelper.localized("Start date"), selection: $customStart, displayedComponents: .date)
                    DatePicker(LocalizationHelper.localized("End date"), selection: $customEnd, displayedComponents: .date)
                }
                .navigationTitle(LocalizationHelper.localized("Custom range…"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(LocalizationHelper.localized("Done")) { showCustomRange = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private var personaMenu: some View {
        Menu {
            ForEach(RidePersona.allCases, id: \.self) { persona in
                Button {
                    if selectedPersonas.contains(persona) { selectedPersonas.remove(persona) }
                    else { selectedPersonas.insert(persona) }
                } label: {
                    Label(LocalizationHelper.localized(persona.displayName), systemImage: selectedPersonas.contains(persona) ? "checkmark" : persona.systemImage)
                }
            }
        } label: {
            Label(LocalizationHelper.localized("Activity"), systemImage: "figure.walk")
        }
        .buttonStyle(.bordered)
    }

    private var dateRangeMenu: some View {
        Menu {
            dateButton(.any, "Any time")
            dateButton(.thisMonth, "This month")
            dateButton(.last3Months, "Last 3 months")
            dateButton(.thisYear, "This year")
            Button(LocalizationHelper.localized("Custom range…")) {
                dateRange = .custom
                showCustomRange = true
            }
        } label: {
            Label(dateRangeTitle, systemImage: "calendar")
        }
        .buttonStyle(.bordered)
    }

    private func dateButton(_ range: HistoryDateRange, _ title: String) -> some View {
        Button {
            dateRange = range
            if range != .custom { showCustomRange = false }
        } label: {
            Label(LocalizationHelper.localized(title), systemImage: dateRange == range ? "checkmark" : "calendar")
        }
    }

    private var dateRangeTitle: String {
        switch dateRange {
        case .any: LocalizationHelper.localized("Any time")
        case .thisMonth: LocalizationHelper.localized("This month")
        case .last3Months: LocalizationHelper.localized("Last 3 months")
        case .thisYear: LocalizationHelper.localized("This year")
        case .custom: LocalizationHelper.localized("Custom range…")
        }
    }

    private func loadSummaries() {
        var descriptor = FetchDescriptor<Ride>(
            // A force-unwrapped optional inside #Predicate -- `$0.endTime != nil &&
            // $0.endTime! > $0.startTime` -- translates to a query that matches nothing, so this
            // screen showed "No rides recorded yet." for every rider regardless of their data.
            // The nil check is expressible; the ordering guard is applied in Swift below, which is
            // free here because the projection is already bounded.
            // TASK-443: a deleted ride is hidden at once, before its points are purged.
            predicate: #Predicate { $0.endTime != nil && !$0.purgePending },
            sortBy: [SortDescriptor(\Ride.startTime, order: .reverse)]
        )
        descriptor.propertiesToFetch = [
            \Ride.id, \Ride.startTime, \Ride.endTime, \Ride.isSynced, \Ride.pendingDelete,
            \Ride.title, \Ride.persona, \Ride.isSample, \Ride.distanceMeters,
            \Ride.movingDurationMillis, \Ride.avgSpeedMps, \Ride.pointCount,
            \Ride.wasGroupRide, \Ride.groupRiderCount,
            \Ride.isBroadcasted, \Ride.liveShareMode,
            \Ride.routePolyline
        ]
        let rides = ((try? modelContext.fetch(descriptor)) ?? []).filter { ride in
            ride.endTime.map { $0 > ride.startTime } ?? false
        }
        let groups = (try? RideJoins.active(in: modelContext, rides: rides)) ?? []
        joined = Dictionary(uniqueKeysWithValues: groups.map { ($0.legs[0].id, $0) })
        let hidden = Set(groups.flatMap { $0.legs.dropFirst().map(\.id) })
        summaries = rides.filter { !hidden.contains($0.id) }.map { ride in
            if let group = joined[ride.id] { return HistoryRideSummary(join: group) }
            return HistoryRideSummary(ride: ride)
        }
    }

    /// The selection's own controls, pinned below the list so the count and the action stay in reach
    /// however far the rider has scrolled.
    private var selectionBar: some View {
        VStack(spacing: 6) {
            if let candidate {
                Button(JoinText.join) { preview = candidate }.disabled(isDeletingSelection)
            }
            if let selectionMessage {
                Text(selectionMessage).font(.footnote).foregroundColor(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    loadSelectedRides()
                } label: {
                    HStack {
                        Image(systemName: "square.and.arrow.up")
                        // "0 rides" on a disabled button says nothing about what to do next; below
                        // two, the label is the instruction.
                        Text(selection.count >= 2
                             ? LocalizationHelper.formatted("%d rides", selection.count)
                             : LocalizationHelper.localized("Select at least two rides to aggregate."))
                    }
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(selection.count >= 2 ? BrandColor.primaryFill : Color.secondary)
                    .cornerRadius(12)
                }
                .disabled(selection.count < 2 || isDeletingSelection)

                // Deleting needs only one ride selected, where sharing needs two — an aggregate of
                // one is not an aggregate, but deleting one is an ordinary thing to want.
                Button {
                    showDeleteSelectionConfirm = true
                } label: {
                    Group {
                        if isDeletingSelection {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "trash").font(.headline)
                        }
                    }
                    .foregroundColor(.white)
                    .frame(width: 56)
                    .padding(.vertical)
                    .background(selection.isEmpty ? Color.secondary : Color.red)
                    .cornerRadius(12)
                }
                .disabled(selection.isEmpty || isDeletingSelection)
                .accessibilityLabel(LocalizationHelper.localized("Delete Ride"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// Deletes every selected ride, cloud first.
    ///
    /// Per ride, and in that order, because the order is the whole guarantee: a ride removed from
    /// this phone but left in the cloud comes back on the next sync, so local deletion is only ever
    /// earned by a cloud deletion that already succeeded. `RideDetailView.deleteRide()` makes the
    /// same bargain for one ride and this is deliberately the same sequence — including the offline
    /// case, where the cloud delete is *queued* rather than failed and the ride stays until it can
    /// be honoured.
    ///
    /// One ride failing does not abandon the rest, and it does not get quietly rounded up into
    /// success either: the outcomes are counted separately and the toast says exactly what happened.
    @MainActor
    private func deleteSelectedRides() {
        guard !isDeletingSelection, !selection.isEmpty else { return }
        isDeletingSelection = true
        let ids = Set(selection)
        let descriptor = FetchDescriptor<Ride>(predicate: #Predicate { ids.contains($0.id) })
        let rides = (try? modelContext.fetch(descriptor)) ?? []

        Task { @MainActor in
            defer { isDeletingSelection = false }
            var deleted = 0
            var queued = 0
            var failed = 0

            for ride in rides {
                do {
                    let outcome = try await FirestoreSyncManager.shared.deleteRideFromCloudIfNeeded(ride)
                    if outcome == .queued {
                        queued += 1
                        continue
                    }
                } catch {
                    failed += 1
                    continue
                }
                // TASK-443: hide now, purge the points in the background.
                RideRemoval.hide(ride)
                deleted += 1
            }

            if deleted > 0 {
                do {
                    try modelContext.save()
                    HomeDashboardRepository.shared.invalidate()
                    RideRemoval.schedulePurge()
                } catch {
                    // The cloud deletions already happened; leaving the local rows behind would
                    // have them reappear as ghosts, so this has to be said out loud rather than
                    // rolled back into silence.
                    modelContext.rollback()
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("Couldn't delete this ride from this device. Please try again."),
                        style: .error
                    )
                    return
                }
            }

            loadSummaries()
            // Selection survives a partial batch: leaving it intact is the only way the rider can
            // see and retry what did not go. A clean run exits, as it always did.
            if failed == 0 {
                selection.removeAll()
                selecting = false
            } else {
                selection = selection.filter { id in rides.contains { $0.id == id && !$0.isDeleted } }
            }

            // A batch can end three ways at once, and saying only the first of them is how a
            // rider concludes that nothing was deleted when in fact most of it was. The clean case
            // keeps its clean sentence; a mixed one lists every outcome that actually occurred.
            if failed == 0 && queued == 0 && deleted > 0 {
                ToastManager.shared.show(
                    message: deleted == 1
                        ? LocalizationHelper.localized("Ride deleted")
                        : LocalizationHelper.formatted("%d rides deleted", deleted),
                    style: .success
                )
            } else if failed == 0 && deleted == 0 && queued > 0 {
                ToastManager.shared.show(
                    message: LocalizationHelper.localized("This ride will be removed when you're back online."),
                    style: .info
                )
            } else if failed > 0 || queued > 0 {
                var parts: [String] = []
                if deleted > 0 { parts.append(LocalizationHelper.formatted("%d deleted", deleted)) }
                if queued > 0 { parts.append(LocalizationHelper.formatted("%d when back online", queued)) }
                if failed > 0 { parts.append(LocalizationHelper.formatted("%d couldn't be deleted", failed)) }
                ToastManager.shared.show(
                    message: parts.joined(separator: " · "),
                    style: failed > 0 ? .error : .info
                )
            }
        }
    }

    /// Selection order is not the order ridden, and the aggregate templates need the latter — so the
    /// ids are kept as tapped and sorted only when the rides themselves are loaded.
    private func toggle(_ id: UUID) {
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
            selectionMessage = nil
        } else if selection.count >= ExportTemplateAggregate.maxRides {
            selectionMessage = LocalizationHelper.localized("You can aggregate up to 8 rides.")
        } else {
            selection.append(id)
            selectionMessage = nil
        }
    }

    /// The list is a projection with no route points in it (`propertiesToFetch`), so the rides the
    /// export needs are fetched here — once, on the way into the sheet, rather than per row.
    private func loadSelectedRides() {
        let ids = Set(selection)
        let descriptor = FetchDescriptor<Ride>(
            predicate: #Predicate { ids.contains($0.id) },
            sortBy: [SortDescriptor(\Ride.startTime)]
        )
        let rides = (try? modelContext.fetch(descriptor)) ?? []
        guard rides.count >= 2 else {
            selectionMessage = LocalizationHelper.localized("Select at least two rides to aggregate.")
            return
        }
        selectedRides = rides
    }

    private func detail(for id: UUID) -> some View {
        if let activity = joined[id], RideJoins.enabled {
            return AnyView(JoinedRideView(activity: activity, preview: false) {
                try RideJoins.undo(activity.id, in: modelContext.container)
                navigationPath.removeAll()
                loadSummaries()
            })
        }
        var descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        if let ride = try? modelContext.fetch(descriptor).first {
            return AnyView(RideDetailView(ride: ride))
        }
        return AnyView(ContentUnavailableView(LocalizationHelper.localized("Activity unavailable"), systemImage: "clock.badge.exclamationmark"))
    }

    private func matchesSearch(_ title: String) -> Bool {
        guard !searchText.isEmpty else { return true }
        let foldedTitle = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let foldedQuery = searchText.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return foldedTitle.contains(foldedQuery)
    }

    private func matchesDate(_ date: Date) -> Bool {
        let calendar = Calendar.current
        let start: Date?
        switch dateRange {
        case .any: start = nil
        case .thisMonth: start = calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))
        case .last3Months: start = calendar.date(byAdding: .month, value: -3, to: Date())
        case .thisYear: start = calendar.date(from: calendar.dateComponents([.year], from: Date()))
        case .custom: start = customStart
        }
        guard let start else { return true }
        return date >= start && date <= (dateRange == .custom ? customEnd : Date())
    }

    private func resetFilters() {
        searchText = ""
        selectedPersonas = Set(RidePersona.allCases)
        dateRange = .any
        selectedDistanceThresholdKm = 0
    }

    private func importGPX(from url: URL) {
        // Both guards used to return silently, which the alert below exists to prevent: a rider who
        // picks a file and sees nothing happen cannot tell a rejected file from a broken picker.
        guard url.startAccessingSecurityScopedResource() else {
            importMessage = LocalizationHelper.localized("Could not open that file")
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let ride = GPXParser().parse(url: url) else {
            importMessage = LocalizationHelper.localized("That file is not a readable GPX track")
            return
        }
        // TASK-275: the typed provenance fact. `sourceInfo` is free text for display and is not
        // safe to branch on; qualification reads this.
        ride.source = RideSource.imported
        // Computes the content hash alongside the route shape, so the duplicate check below has
        // something to compare.
        ride.refreshDashboardMetadata()

        // TASK-275: dedupe by track identity. This path previously had no duplicate check at all —
        // not even the id check Android had — so importing the same file twice produced two rides
        // and double-counted its minutes in every aggregate, with nobody acting in bad faith.
        if let hash = ride.contentHash {
            var descriptor = FetchDescriptor<Ride>(
                predicate: #Predicate { $0.contentHash == hash && $0.pendingDelete == false }
            )
            descriptor.fetchLimit = 1
            if let existing = try? modelContext.fetch(descriptor), existing.isEmpty == false {
                importMessage = LocalizationHelper.localized("This ride is already in your history")
                return
            }
        }
        modelContext.insert(ride)
        try? modelContext.save()
        loadSummaries()
        HomeDashboardRepository.shared.invalidate()
        FirestoreSyncManager.shared.syncRide(ride)
    }

    private func deleteSampleRide(id: UUID) {
        var descriptor = FetchDescriptor<Ride>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        guard let rides = try? modelContext.fetch(descriptor),
              let ride = rides.first,
              ride.isSample else { return }
        RideRemoval.hide(ride)
        try? modelContext.save()
        RideRemoval.schedulePurge()
        loadSummaries()
        HomeDashboardRepository.shared.invalidate()
    }
}

struct CompactRideSummaryRow: View {
    let summary: HistoryRideSummary
    /// TASK-232: an extra fact the caller wants on the metrics row. Community passes the group's
    /// rider count here. Nil on every other call site, which is every call site but one.
    var trailingLabel: String? = nil

    private var showLiveBadge: Bool {
        summary.liveShareMode != nil || summary.isBroadcasted
    }

    private var showGroupBadge: Bool {
        summary.wasGroupRide && trailingLabel == nil
    }

    var body: some View {
        HStack(spacing: 12) {
            // TASK-246: the ride's own route again, as in 1.8.4. The shape comes off the row, so
            // the projection still never fetches `points` -- which was the reason 1.8.5 replaced
            // this with a single glyph in the first place.
            RouteThumbnail(
                routePolyline: summary.routePolyline,
                pointCount: summary.pointCount,
                distanceMeters: summary.distanceMeters
            )
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: summary.persona.systemImage).foregroundStyle(.secondary)
                    Text(summary.title ?? LocalizationHelper.localized("TrackMe Ride"))
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Image(systemName: summary.isSynced ? "checkmark.icloud.fill" : "exclamationmark.icloud")
                        .foregroundStyle(summary.isSynced ? BrandColor.success : .orange)
                }
                Text(LocalizationHelper.mediumDateTime(summary.startTime, includeTime: true))
                    .font(.caption2).foregroundStyle(.secondary)
                if showLiveBadge || showGroupBadge {
                    HStack(spacing: 6) {
                        if showLiveBadge {
                            let label = summary.liveShareMode == LiveShareIntervals.modePartial
                                ? LocalizationHelper.localized("Partial Live")
                                : LocalizationHelper.localized("Live")
                            Label(label, systemImage: "antenna.radiowaves.left.and.right")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(liveCyan.opacity(0.16), in: Capsule())
                                .foregroundStyle(liveCyan)
                        }
                        if showGroupBadge {
                            let label: String = {
                                if let count = summary.groupRiderCount, count > 1 {
                                    return LocalizationHelper.formatted("Group · %d", count)
                                }
                                return LocalizationHelper.localized("Group")
                            }()
                            Label(label, systemImage: "person.2.fill")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.indigo.opacity(0.16), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                    }
                }
                HStack(spacing: 8) {
                    Text(HistoryMetricFormat.km(summary.distanceMeters / 1000)).font(.caption2.weight(.bold)).foregroundStyle(BrandColor.primary)
                    Text(summary.movingDurationMillis.map { HistoryMetricFormat.duration(TimeInterval($0) / 1000) } ?? LocalizationHelper.localized("Unknown"))
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(HistoryMetricFormat.kmh(summary.avgSpeedMps * 3.6)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    if let trailingLabel {
                        Text(trailingLabel).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var liveCyan: Color {
        Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0)
    }
}

struct CompactRideRowView: View {
    let ride: Ride

    var body: some View {
        CompactRideSummaryRow(summary: HistoryRideSummary(ride: ride))
    }
}

struct FilterChipView: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.caption.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 6)
                .background(isSelected ? BrandColor.primaryFill : Color(uiColor: .tertiarySystemFill))
                .foregroundColor(isSelected ? BrandColor.onPrimary : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
