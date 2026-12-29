import SwiftUI
import MapKit
import SwiftData

struct RideDetailView: View {
    @Bindable var ride: Ride
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var unitSettings = UnitSettings.shared
    
    // UI States
    @State private var isEditingTitle = false
    @State private var editTitleText = ""
    @State private var mapStyle: TrackMeMapStyle = .standard
    
    // Scrubber
    @State private var scrubIndex: Int?
    
    // Export/Share States
    @State private var snapshotImage: UIImage?
    @State private var gpxURL: URL?
    
    // Dialogs
    @State private var showDeleteConfirm = false
    @State private var showImagePreview = false
    @State private var isDeletingRide = false
    @State private var showRecordingDetails = false
    /// TASK-253: lets the rider put the hidden tail back. Not persisted — it is a way of looking at
    /// one ride, not a preference about all of them.
    @State private var showFullRecording = false

    // TASK-419: G1/G2 Ride Details inspection state (gated by rx_ride_inspection)
    @State private var rideInspectionEnabled = FeatureFlagsManager.shared.isEnabled(.rxRideInspection)
    @State private var routeMarkersEnabled = FeatureFlagsManager.shared.isEnabled(.rxRouteMarkers)
    @State private var pathMatchingEnabled = FeatureFlagsManager.shared.isEnabled(.rxPathMatching)
    @State private var achievementsEnabled = FeatureFlagsManager.shared.isEnabled(.rxAchievements)
    @State private var fastestSplitsEnabled = FeatureFlagsManager.shared.isEnabled(.rxFastestSplits)
    /// TASK-422: cached, because timing a fastest award walks the points and the body redraws while scrubbing.
    @State private var earnedAwards: [EarnedAchievement] = []
    @State private var activePassCluster: RouteMarkerCluster? = nil
    @State private var chartReadModel: RideChartReadModel = .empty
    /// The same ride's axis with "Show auto-pauses" off: auto strips take no width, so the lines
    /// close up. Built with `chartReadModel`, off the main thread for long rides.
    @State private var chartReadModelAutoPausesHidden: RideChartReadModel = .empty
    @State private var cachedCumDistances: [Double] = []
    /// TASK-444: whether any point has altitude; nil until the points are read.
    @State private var rideHasAltitudeData: Bool? = nil
    @State private var cachedDisplayRuns: [[CLLocationCoordinate2D]] = []
    @State private var cachedOverviewClusters: [RouteMarkerCluster] = []
    @State private var cachedZoomedClusters: [RouteMarkerCluster] = []
    @State private var chartBuildTask: Task<Void, Never>? = nil
    /// TASK-443: the first bounded chart model hasn't arrived yet. Until it does, a long ride shows
    /// a placeholder rather than `CombinedMetricLineChart`, which plots every point (~57,600 marks
    /// for 8 h) and held the main thread for ~30 s while the model was built in the background.
    @State private var chartModelPending = true
    @State private var chartViewport: RideChartViewport = .full
    @State private var showAutoPauses = true
    @State private var expandedInspect = false
    @State private var compactVisibleClusters: [RouteMarkerCluster] = []
    @State private var savedMapRegion: MKCoordinateRegion? = nil
    @State private var compactMapPosition: MapCameraPosition = .automatic
    @State private var didSeedMapPosition = false
    
    private func refreshEarnedAwards() {
        earnedAwards = EarnedAwards.shown(for: ride, points: allPoints, achievements: achievementsEnabled, fastestSplits: fastestSplitsEnabled)
    }

    /// TASK-443: sorted once per screen, not on every read (see `RideDetailPointCache`).
    @State private var pointCache = RideDetailPointCache()

    /// Everything the device recorded, in order.
    private var allPoints: [GPSPoint] { pointCache.all(for: ride) }

    /// TASK-257: the persona sets the gap rule's speed ceiling.
    private var ridePersona: RidePersona { ride.ridePersona }

    /// Contiguous stretches that were actually recorded — each drawn as a solid line.
    private var recordedRuns: [[GPSPoint]] {
        let persona = ridePersona
        return pointCache.memoized("runs.\(showFullRecording).\(persona.rawValue)", for: ride) {
            RideGaps.recordedRuns(sortedPoints, persona: persona)
        }
    }

    /// The joins between consecutive runs, drawn dashed. Two coordinates each.
    private var gapJoins: [[CLLocationCoordinate2D]] {
        pointCache.memoized("joins.\(showFullRecording).\(ridePersona.rawValue)", for: ride) { computeGapJoins() }
    }

    private func computeGapJoins() -> [[CLLocationCoordinate2D]] {
        let runs = recordedRuns
        guard runs.count > 1 else { return [] }
        return (1..<runs.count).compactMap { index in
            guard let from = runs[index - 1].last, let to = runs[index].first else { return nil }
            return [from.coordinate, to.coordinate]
        }
    }

    /// TASK-253: the stationary head and tail a rider did not mean to record.
    private var trim: RideTrim { pointCache.trim(for: ride) }

    /// What the chart, map and scrubber draw.
    ///
    /// A display window, not an edit — nothing is stored or deleted, so `showFullRecording` simply
    /// stops applying it and there is no undo to build. The stat grid deliberately still reads the
    /// full aggregate, which is already correct: moving duration excludes paused samples, so the
    /// forgotten time was never in "Duration", and it belongs in "Total" because the ride did span
    /// that wall time.
    private var sortedPoints: [GPSPoint] {
        pointCache.displayed(for: ride, full: showFullRecording)
    }
    
    private var cumulativeDistances: [Double] {
        let pts = sortedPoints
        guard !pts.isEmpty else { return [] }
        if ride.trackingAlgorithmVersion == 2 {
            // Boundary markers from older V2 builds may lack a checkpoint. Carry
            // the last known value; never substitute a chord across a pause.
            var distance = 0.0
            return pts.map { point in
                if let checkpoint = point.cumulativeDistanceMeters, checkpoint.isFinite {
                    distance = max(distance, checkpoint)
                }
                return distance
            }
        }
        var distances = [Double](repeating: 0, count: pts.count)
        var totalDist = 0.0
        for i in 1..<pts.count {
            let p1 = CLLocation(latitude: pts[i-1].latitude, longitude: pts[i-1].longitude)
            let p2 = CLLocation(latitude: pts[i].latitude, longitude: pts[i].longitude)
            totalDist += p1.distance(from: p2)
            distances[i] = totalDist
        }
        return distances
    }
    
    private var maxGForce: Double {
        pointCache.memoized("maxG.\(showFullRecording)", for: ride) { computeMaxGForce() }
    }

    private func computeMaxGForce() -> Double {
        let pts = sortedPoints
        guard pts.count > 1 else { return 0.0 }
        var maxAccel = 0.0
        for i in 1..<pts.count {
            let dt = pts[i].timestamp.timeIntervalSince(pts[i-1].timestamp)
            if dt > 0 {
                let dv = abs(pts[i].speed - pts[i-1].speed)
                let accel = dv / dt
                maxAccel = max(maxAccel, accel)
            }
        }
        return maxAccel / 9.81
    }
    
    var body: some View {
        // TASK-245, shvm: no `.edgesIgnoringSafeArea(.top)` here. It made the scroll content start
        // underneath the navigation bar, so the summary card opened with its heading and its first
        // label row already hidden behind the toolbar and the rider had to drag down to read stats
        // that were supposed to be the first thing on the screen. Nothing needs the top bleed: the
        // map is the *second* element, not the first, so ignoring that inset bought no edge-to-edge
        // anywhere and only cost the summary its top. The background on line ~189 still ignores all
        // edges, which is what actually paints behind the bars.
        ScrollView {
            VStack(spacing: 0) {
                // Summary Section
                rideSummaryCard
                    .padding(.horizontal)
                    .padding(.top, 16)

                if !earnedAwards.isEmpty {
                    EarnedAwardsCard(awards: earnedAwards, persona: ridePersona, unit: unitSettings.unit)
                        .padding(.horizontal)
                        .padding(.top, 12)
                }

                if !(ride.points?.isEmpty ?? true) {
                    Button(action: { showImagePreview = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up.fill")
                                .font(.subheadline)
                            Text(LocalizationHelper.localized("Share Card & Video"))
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(BrandColor.primary)
                        .foregroundColor(.black)
                        .cornerRadius(12)
                    }
                    .padding(.horizontal)
                    .padding(.top, 12)
                }

                // Map Section
                mapView
                    .frame(height: 320)
                    .frame(maxWidth: .infinity)
                
                if !sortedPoints.isEmpty {
                    // Analytics Section
                    VStack(spacing: 16) {
                        // TASK-253: the trim announces itself. Quietly dropping part of someone's
                        // own recording would be the same class of problem as deleting it — they
                        // would have no way to know the chart was not the whole ride, and no way to
                        // ask for it back. One line and one tap, above the chart it explains.
                        if trim.isTrimmed {
                            HStack {
                                Text(LocalizationHelper.formatted(
                                    "%@ of inactivity hidden",
                                    formatDuration(trim.totalTrimmedSeconds)
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                Spacer()
                                Button(showFullRecording
                                       ? LocalizationHelper.localized("Hide")
                                       : LocalizationHelper.localized("Show all")) {
                                    showFullRecording.toggle()
                                }
                                .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal)
                            .padding(.top, 12)
                        }

                        let liveIntervals = liveShareIntervals
                        let index = min(sortedPoints.count - 1, max(0, scrubIndex ?? (sortedPoints.count - 1)))
                        let elapsed = sortedPoints[index].timestamp.timeIntervalSince(ride.startTime)
                        let inLiveWindow = LiveShareIntervals.containsDate(
                            liveIntervals,
                            date: sortedPoints[index].timestamp
                        )
                        let distances = cachedCumDistances.count == sortedPoints.count ? cachedCumDistances : cumulativeDistances
                        let distAtIndex: (Int) -> String = { idx in
                            let safe = min(max(idx, 0), max(0, distances.count - 1))
                            return UnitFormatter.distance(meters: distances.isEmpty ? 0 : distances[safe], unit: unitSettings.unit)
                        }

                        if rideInspectionEnabled, chartModelPending, !chartReadModel.isPlottable,
                           sortedPoints.count > RideDetailView.syncChartModelLimit {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(UIColor.secondarySystemBackground))
                                .frame(height: 190 + 24)
                                .overlay(ProgressView())
                                .padding(.horizontal)
                                .padding(.top, 12)
                        } else if rideInspectionEnabled, activeChartModel.isPlottable {
                            // The expand icon lives on the chart's legend row; this bar only appears
                            // when it has a chip or a zoom to reset, so no empty row sits under the map.
                            let hasAutoPauses = !activeChartModel.autoPauseIntervals.isEmpty
                            if hasAutoPauses || chartViewport.isZoomed {
                                RideChartControlsBar(
                                    viewport: chartViewport,
                                    showAutoPauses: showAutoPauses,
                                    hasAutoPauses: hasAutoPauses,
                                    onToggleAutoPauses: {
                                        showAutoPauses.toggle()
                                        TelemetryManager.shared.trackAutoPauseToggled(shown: showAutoPauses)
                                    },
                                    onReset: { chartViewport = .full },
                                    showFullRide: true
                                )
                                .padding(.horizontal)
                                .padding(.top, 12)
                            }

                            RideBoundedInspectionChart(
                                points: sortedPoints,
                                readModel: activeChartModel,
                                viewport: $chartViewport,
                                showAutoPauses: showAutoPauses,
                                scrubIndex: index,
                                onScrub: { scrubIndex = $0 },
                                liveShareIntervals: liveIntervals,
                                onExpand: {
                                    TelemetryManager.shared.trackRideDetailExpanded(surface: "chart")
                                    expandedInspect = true
                                },
                                accessibilityDescription: chartAccessibilityDescription
                            )
                            .padding(.horizontal)
                            .padding(.top, hasAutoPauses || chartViewport.isZoomed ? 0 : 12)

                            RideInspectorSummaryRow(
                                readModel: activeChartModel,
                                scrubIndex: index,
                                distanceText: distAtIndex(index),
                                isLiveWindow: inLiveWindow,
                                showAutoPauses: showAutoPauses,
                                onFocusPause: { pause in
                                    if activeChartModel.maxVisualX > 0 {
                                        let pad = max(pause.endVisualX - pause.startVisualX, activeChartModel.maxVisualX * 0.01) * 0.5
                                        chartViewport = chartViewport.focusInterval(
                                            start: (pause.startVisualX - pad) / activeChartModel.maxVisualX,
                                            end: (pause.endVisualX + pad) / activeChartModel.maxVisualX
                                        )
                                    }
                                }
                            )
                            .padding(.horizontal)
                        } else {
                            CombinedMetricLineChart(
                                points: sortedPoints,
                                scrubIndex: scrubIndex ?? (sortedPoints.count - 1),
                                onScrub: { scrubIndex = $0 },
                                liveShareIntervals: liveIntervals
                            )
                                .padding(.horizontal)
                                .padding(.top, 16)

                            HStack(spacing: 8) {
                                Text(LocalizationHelper.formatted(
                                    "Time: %@  |  Dist: %@",
                                    formatDuration(elapsed),
                                    UnitFormatter.distance(meters: distances.indices.contains(index) ? distances[index] : 0, unit: unitSettings.unit)
                                ))
                                    .font(.system(.subheadline, design: .default, weight: .bold))
                                    .foregroundColor(.secondary)

                                if inLiveWindow {
                                    Label(LocalizationHelper.localized("Live Share"), systemImage: "antenna.radiowaves.left.and.right")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(liveCyan.opacity(0.18), in: Capsule())
                                        .foregroundStyle(liveShareInk)
                                }
                            }
                        }

                        if ride.ridePersona != .auto {
                            Text("\(ride.ridePersona.emoji) \(ride.ridePersona.displayName)")
                                .font(.system(.subheadline, weight: .semibold))
                                .foregroundColor(.secondary)
                                .accessibilityLabel(ride.ridePersona.displayName)
                        }
                        
                        
                        // Recording details stay after the route and chart so diagnostics remain
                        // available without competing with the summary a rider reads first.
                        recordingDetailsCard
                            .padding(.horizontal)
                        
                    }
                } else {
                    Text("No GPS Data Available")
                        .foregroundColor(.secondary)
                        .padding(.top, 40)
                }

                // TASK-245, shvm: outside the points check. A ride with no points is precisely the
                // one a rider wants rid of, and hiding Delete with the charts left the only way out
                // a swipe on the History row — undiscoverable from here. Share guards on the ride
                // having points and GPX on `gpxURL` (nil without them), so this degrades to Delete
                // alone. Android already behaved this way: its "No GPS data available" is only the
                // map's empty state, not a gate on the whole tail.
                actionButtons
                    .padding(.vertical, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    if isEditingTitle {
                        TextField("Ride Name", text: $editTitleText)
                            .textFieldStyle(RoundedBorderTextFieldStyle())
                            .frame(minWidth: 150)
                    } else {
                        Text(ride.title ?? "Ride Details")
                            .font(.headline)
                    }
                    if ride.isSample {
                        Text(LocalizationHelper.localized("Sample"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BrandColor.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(BrandColor.primary.opacity(0.12), in: Capsule())
                    }
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if isEditingTitle {
                    Button("Done") {
                        isEditingTitle = false
                        if !editTitleText.isEmpty {
                            ride.title = editTitleText
                            try? modelContext.save()
                            ToastManager.shared.show(message: LocalizationHelper.localized("Ride updated"), style: .success)
                        }
                    }
                } else {
                    Button(action: {
                        editTitleText = ride.title ?? ""
                        isEditingTitle = true
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                            Text("Edit")
                        }
                    }
                }
            }
        }
        .background(Color(UIColor.systemBackground).edgesIgnoringSafeArea(.all))
        .onAppear {
            rideInspectionEnabled = FeatureFlagsManager.shared.isEnabled(.rxRideInspection)
            routeMarkersEnabled = FeatureFlagsManager.shared.isEnabled(.rxRouteMarkers)
            pathMatchingEnabled = FeatureFlagsManager.shared.isEnabled(.rxPathMatching)
            achievementsEnabled = FeatureFlagsManager.shared.isEnabled(.rxAchievements)
            fastestSplitsEnabled = FeatureFlagsManager.shared.isEnabled(.rxFastestSplits)
            refreshEarnedAwards()
            rebuildChartReadModel()
            if snapshotImage == nil {
                ImageExporter.generateSnapshot(for: ride) { img in
                    self.snapshotImage = img
                }
            }
            if gpxURL == nil {
                gpxURL = GPXExporter.generateGPX(from: ride)
            }
        }
        .onChange(of: ride.earnedAchievementsJson) { _, _ in refreshEarnedAwards() }
        .onChange(of: ride.distanceMeters) { _, _ in refreshEarnedAwards() }
        .onChange(of: showFullRecording) { _, _ in
            rebuildChartReadModel()
        }
        .onChange(of: unitSettings.unit) { _, _ in
            rebuildRunWalkCache(pts: sortedPoints)
        }
        .trackScreen("ride_detail")
        .alert(isPresented: $showDeleteConfirm) {
            Alert(
                title: Text("Delete Ride"),
                message: Text("Are you sure you want to delete this ride? This action cannot be undone."),
                primaryButton: .destructive(Text("Delete")) {
                    deleteRide()
                },
                secondaryButton: .cancel()
            )
        }
    }

    @MainActor
    private func deleteRide() {
        guard !isDeletingRide else { return }
        isDeletingRide = true

        Task { @MainActor in
            do {
                let outcome = try await FirestoreSyncManager.shared.deleteRideFromCloudIfNeeded(ride)
                if outcome == .queued {
                    isDeletingRide = false
                    ToastManager.shared.show(
                        message: LocalizationHelper.localized("This ride will be removed when you're back online."),
                        style: .info
                    )
                    dismiss()
                    return
                }
            } catch let error as RideCloudDeletionError {
                isDeletingRide = false
                let message: String
                switch error {
                case .signInRequired:
                    message = "Sign in to delete this synced ride from all devices."
                case .rejected:
                    message = "Couldn't delete this ride from the cloud. Check your connection and try again."
                }
                ToastManager.shared.show(
                    message: LocalizationHelper.localized(message),
                    style: .error
                )
                return
            } catch {
                isDeletingRide = false
                ToastManager.shared.show(
                    message: LocalizationHelper.localized("Couldn't delete this ride from the cloud. Check your connection and try again."),
                    style: .error
                )
                return
            }

            // TASK-443: hide now, purge the points in the background once this screen is gone.
            RideRemoval.hide(ride)
            do {
                try modelContext.save()
                HomeDashboardRepository.shared.invalidate()
                RideRemoval.schedulePurge()
                dismiss()
            } catch {
                modelContext.rollback()
                isDeletingRide = false
                ToastManager.shared.show(
                    message: LocalizationHelper.localized(
                        "Couldn't delete this ride from this device. Please try again."
                    ),
                    style: .error
                )
            }
        }
    }
    
    /// The solid route lines: each recorded run with at least two points (TASK-443: once per screen).
    private var recordedRunLines: [[CLLocationCoordinate2D]] {
        pointCache.memoized("runLines.\(showFullRecording).\(ridePersona.rawValue)", for: ride) {
            recordedRuns.filter { $0.count >= 2 }.map { $0.map(\.coordinate) }
        }
    }

    /// The inline chart's spoken summary (TASK-443: once per screen, display window and unit).
    private var chartAccessibilityDescription: String {
        let unit = unitSettings.unit
        return pointCache.memoized("a11y.\(showFullRecording).\(unit)", for: ride) {
            ChartAccessibility.description(points: sortedPoints, unit: unit)
        }
    }

    /// The drawn route's coordinates (TASK-443: read from the points once per screen).
    private var routeCoordinates: [CLLocationCoordinate2D] {
        pointCache.memoized("coords.\(showFullRecording)", for: ride) { sortedPoints.map(\.coordinate) }
    }

    /// The drawn route's extent, for the map's camera and bounds (TASK-443: once per screen).
    private var routeBounds: (minLat: Double, maxLat: Double, minLng: Double, maxLng: Double) {
        pointCache.memoized("bounds.\(showFullRecording)", for: ride) {
            var minLat = Double.infinity, maxLat = -Double.infinity
            var minLng = Double.infinity, maxLng = -Double.infinity
            for c in routeCoordinates {
                minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
                minLng = min(minLng, c.longitude); maxLng = max(maxLng, c.longitude)
            }
            guard minLat.isFinite, minLng.isFinite else { return (0, 0, 0, 0) }
            return (minLat, maxLat, minLng, maxLng)
        }
    }

    @ViewBuilder
    var mapView: some View {
        if !sortedPoints.isEmpty {
            let coordinates = routeCoordinates
            let bounds = routeBounds
            let minLat = bounds.minLat
            let maxLat = bounds.maxLat
            let minLng = bounds.minLng
            let maxLng = bounds.maxLng
            
            let center = CLLocationCoordinate2D(
                latitude: (minLat + maxLat) / 2,
                longitude: (minLng + maxLng) / 2
            )
            let span = MKCoordinateSpan(
                latitudeDelta: (maxLat - minLat) * 1.5 + 0.005,
                longitudeDelta: (maxLng - minLng) * 1.5 + 0.005
            )
            
            // TASK-251, shvm: the map let you pan and zoom to anywhere on earth, so a small window
            // could end up showing empty ocean with no polyline in it. The region above already
            // framed the route on load, but nothing kept the camera there afterwards -- the first
            // drag left the ride behind.
            //
            // `mapCameraBounds` fences the camera to a padded box around the route and caps how far
            // it can pull back. Rotation, tilt and zooming *in* are untouched, which is the part
            // shvm liked. The padding is a fraction of the route's own span rather than a fixed
            // degree amount, because a 300 m loop and a 300 km tour need very different slack.
            let cameraBounds = MapCameraBounds(
                centerCoordinateBounds: MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(
                        latitudeDelta: min(span.latitudeDelta, 170),
                        longitudeDelta: min(span.longitudeDelta, 350)
                    )
                ),
                // Matches Android's min-zoom cap: roughly the whole padded route and no more.
                maximumDistance: routeMaximumCameraDistance(
                    latitudeDelta: maxLat - minLat,
                    longitudeDelta: maxLng - minLng,
                    centerLatitude: center.latitude
                )
            )

            GeometryReader { layout in
                MapReader { proxy in
                    Map(position: $compactMapPosition, bounds: cameraBounds) {
                        // TASK-257, shvm: a solid line asserts "this is where you went". Across a stretch
                        // that was never recorded — a manual pause, a tunnel — it asserts a route nobody
                        // rode, straight through buildings. Recorded runs stay solid; the joins between them
                        // are dashed, which reads as "we do not know" rather than as a road.
                        let showRunWalkOverlay = routeMarkersEnabled && RunWalkRouteOverlay.isEligible(ridePersona)
                        let isOverviewScale: Bool = {
                            guard let region = savedMapRegion else { return true }
                            return max(region.span.latitudeDelta, region.span.longitudeDelta) > 0.012
                        }()
                        let runStrokeWidth = showRunWalkOverlay
                            ? RunWalkRouteOverlay.strokeWidthPt(persona: ridePersona, isZoomedIn: !isOverviewScale)
                            : 5.0
                        let linesToDraw: [[CLLocationCoordinate2D]] = showRunWalkOverlay && !cachedDisplayRuns.isEmpty
                            ? cachedDisplayRuns
                            : recordedRunLines

                        ForEach(Array(linesToDraw.enumerated()), id: \.offset) { _, displayCoords in
                            if displayCoords.count >= 2 {
                                MapPolyline(coordinates: displayCoords)
                                    .stroke(BrandColor.primary, lineWidth: runStrokeWidth)
                            }
                        }
                        ForEach(showRunWalkOverlay ? compactVisibleClusters : []) { cluster in
                            let selectedMarker = scrubIndex.flatMap { idx in cluster.markers.first { $0.rawIndex == idx } }
                            Annotation(cluster.label, coordinate: cluster.coordinate, anchor: .bottom) {
                                Button {
                                    if cluster.isMultiPass {
                                        activePassCluster = cluster
                                    } else if let first = cluster.markers.first {
                                        scrubIndex = min(max(first.rawIndex, 0), max(0, sortedPoints.count - 1))
                                    }
                                } label: {
                                    RouteDistanceShieldView(
                                        label: cluster.label,
                                        highlighted: selectedMarker != nil,
                                        bearingDegrees: selectedMarker?.bearingDegrees
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                            .annotationTitles(.hidden)
                        }
                        ForEach(Array(gapJoins.enumerated()), id: \.offset) { _, join in
                            MapPolyline(coordinates: join)
                                .stroke(
                                    BrandColor.primary.opacity(0.55),
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 10])
                                )
                        }
                
                        Marker(LocalizationHelper.localized("Map Start"), coordinate: coordinates.first!)
                            .tint(BrandColor.primary)
                
                        Marker(LocalizationHelper.localized("Finish"), coordinate: coordinates.last!)
                            .tint(BrandColor.destructive)
                
                        if let idx = scrubIndex, idx < coordinates.count {
                            Annotation("Scrubber", coordinate: coordinates[idx]) {
                                Circle()
                                    .fill(BrandColor.primary)
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 3))
                                    .shadow(radius: 3)
                            }
                        }
                    }
                    .mapStyle(mapStyle.mapKitStyle)
                    .frame(minWidth: 1) // Prevents zero-width CAMetalLayer initialization warnings
                    .overlay(alignment: .topTrailing) {
                        MapStyleMenu(selection: $mapStyle) {
                            Image(systemName: "map")
                                .font(.title2)
                                .foregroundColor(.primary)
                                .padding(12)
                                .background(.regularMaterial)
                                .clipShape(Circle())
                                .shadow(radius: 4)
                        }
                        .padding()
                    }
                    .onMapCameraChange(frequency: .continuous) { context in
                        updateCompactMarkers(proxy, size: layout.size, region: context.region)
                    }
                    .onMapCameraChange(frequency: .onEnd) { context in
                        if rideInspectionEnabled || (routeMarkersEnabled && RunWalkRouteOverlay.isEligible(ridePersona)) {
                            savedMapRegion = context.region
                        }
                    }
                    .onChange(of: layout.size, initial: true) { _, size in
                        updateCompactMarkers(proxy, size: size, region: savedMapRegion ?? MKCoordinateRegion(center: center, span: span))
                    }
                    .onChange(of: cachedZoomedClusters) { _, _ in
                        updateCompactMarkers(proxy, size: layout.size, region: savedMapRegion ?? MKCoordinateRegion(center: center, span: span))
                    }
                    .onAppear {
                        if !didSeedMapPosition {
                            didSeedMapPosition = true
                            compactMapPosition = .region(MKCoordinateRegion(center: center, span: span))
                        }
                    }
                    .onChange(of: expandedInspect) { _, isOpen in
                        if rideInspectionEnabled, !isOpen, let region = savedMapRegion {
                            compactMapPosition = .region(region)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if rideInspectionEnabled {
                            Button(action: {
                                TelemetryManager.shared.trackRideDetailExpanded(surface: "map")
                                expandedInspect = true
                            }) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(.primary)
                                    .padding(10)
                                    .background(.regularMaterial, in: Circle())
                                    .shadow(radius: 3)
                            }
                            .accessibilityLabel(LocalizationHelper.localized("Expand map"))
                            .padding(12)
                        }
                    }
                }
            }
            .fullScreenCover(isPresented: $expandedInspect) {
                let defaultRegion = MKCoordinateRegion(center: center, span: span)
                SplitRideInspectionSheet(
                    recordedRuns: recordedRuns,
                    gapJoins: gapJoins,
                    coordinates: coordinates,
                    bounds: cameraBounds,
                    cameraRegion: Binding(
                        get: { savedMapRegion ?? defaultRegion },
                        set: { savedMapRegion = $0 }
                    ),
                    mapStyle: $mapStyle,
                    defaultRegion: defaultRegion,
                    showRunWalkOverlay: routeMarkersEnabled && RunWalkRouteOverlay.isEligible(ridePersona),
                    ridePersona: ridePersona,
                    displayRuns: cachedDisplayRuns,
                    overviewClusters: cachedOverviewClusters,
                    zoomedClusters: cachedZoomedClusters,
                    rideStartDate: ride.startTime,
                    unit: unitSettings.unit,
                    points: sortedPoints,
                    readModel: activeChartModel,
                    viewport: $chartViewport,
                    showAutoPauses: $showAutoPauses,
                    scrubIndex: $scrubIndex,
                    distanceTextAt: { index in
                        UnitFormatter.distance(meters: cachedCumDistances.indices.contains(index)
                            ? cachedCumDistances[index] : 0, unit: unitSettings.unit)
                    },
                    liveShareIntervals: liveShareIntervals
                )
            }
            .sheet(item: $activePassCluster) { cluster in
                RoutePassPickerSheet(
                    cluster: cluster,
                    rideStartDate: ride.startTime,
                    unit: unitSettings.unit,
                    onSelectRawIndex: { selectedIdx in
                        scrubIndex = min(max(selectedIdx, 0), max(0, sortedPoints.count - 1))
                    }
                )
            }
        } else {
            Rectangle()
                .fill(Color(UIColor.secondarySystemBackground))
                .overlay(Text("No GPS Data").foregroundColor(.secondary))
        }
    }
    
    private func updateCompactMarkers(_ proxy: MapProxy, size: CGSize, region: MKCoordinateRegion) {
        guard !expandedInspect, routeMarkersEnabled, RunWalkRouteOverlay.isEligible(ridePersona) else { return }
        let overview = max(region.span.latitudeDelta, region.span.longitudeDelta) > 0.012
        let candidates = overview ? cachedOverviewClusters : cachedZoomedClusters
        let next = InspectionViewport.spaced(candidates, in: size) { proxy.convert($0.coordinate, to: .local) }
        if compactVisibleClusters != next { compactVisibleClusters = next }
    }

    /// Spoken value for the timeline scrubber at the given sample index.
    private func scrubberAccessibilityValue(index: Int) -> String {
        guard index >= 0, index < sortedPoints.count else { return "" }
        let elapsed = sortedPoints[index].timestamp.timeIntervalSince(ride.startTime)
        let speed = UnitFormatter.speed(mps: sortedPoints[index].speed, unit: unitSettings.unit)
        return LocalizationHelper.formatted(
            "Time %@, speed %@",
            formatDuration(elapsed),
            speed
        )
    }
    
    private var liveShareIntervals: [LiveShareInterval] {
        LiveShareIntervals.parse(ride.liveShareIntervalsJson)
    }

    private var liveCyan: Color {
        Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0)
    }

    /// Text ink for Live Share chips, measured on the chip's own cyan fill. Dark: `liveCyan` (about 7:1).
    /// Light: #155E75, 5.50:1 on the card's badge and 6.15:1 on the chart chip; `liveCyan` was 2.06:1 there.
    private var liveShareInk: Color {
        colorScheme == .dark
            ? liveCyan
            : Color(red: 21.0 / 255.0, green: 94.0 / 255.0, blue: 117.0 / 255.0)
    }

    @ViewBuilder
    var rideSummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            let aggregate = ride.aggregateSnapshot
            let totalDistMeters = aggregate.distanceMeters
            let duration = Double(aggregate.movingDurationMillis) / 1_000
            let avgSpeedMps = aggregate.avgSpeedMps
            // TASK-241: `DateFormatter.localizedString` formats in `Locale.current` — the *device*
            // language — so a French UI printed an English date. Same defect as the strings, one
            // layer down: a rider who set the app to French still read "28 Aug 2026 at 7:32 AM".
            let dateStr = LocalizationHelper.mediumDateTime(ride.startTime, includeTime: true)
            let usesPace = ride.ridePersona == .walk || ride.ridePersona == .run
            let showLiveBadge = ride.liveShareMode != nil || ride.isBroadcasted
            let showGroupBadge = ride.wasGroupRide

            VStack(alignment: .leading, spacing: 6) {
                Text("Ride Stats")
                    .font(.title2).bold()
                    .foregroundColor(.primary)
                    .accessibilityAddTraits(.isHeader)

                // TASK-229: start time reads as a caption under the heading, not as a grid cell. In
                // a third of a row a date plus a time was always truncated to "Aug 23, 2026 - ...",
                // which drops the half a rider is looking for and says less than 1.8.4 did.
                Text(dateStr)
                    .font(.subheadline)
                    .foregroundColor(BrandColor.cardSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if showLiveBadge || showGroupBadge {
                    let liveInk = liveShareInk
                    let groupInk = colorScheme == .dark
                        ? Color(red: 165.0 / 255.0, green: 180.0 / 255.0, blue: 252.0 / 255.0) // #A5B4FC, 6.89:1 on Dark card
                        : Color(red: 67.0 / 255.0, green: 56.0 / 255.0, blue: 202.0 / 255.0) // #4338CA, 5.28:1 on Light card
                    HStack(spacing: 8) {
                        if showLiveBadge {
                            let label = ride.liveShareMode == LiveShareIntervals.modePartial
                                ? LocalizationHelper.localized("Partial Live")
                                : LocalizationHelper.localized("Live Shared")
                            Label(label, systemImage: "antenna.radiowaves.left.and.right")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(liveCyan.opacity(0.20), in: Capsule())
                                .foregroundStyle(liveInk)
                        }
                        if showGroupBadge {
                            let label: String = {
                                if let count = ride.groupRiderCount, count > 1 {
                                    return LocalizationHelper.formatted("Group Ride · %d", count)
                                }
                                return LocalizationHelper.localized("Group Ride")
                            }()
                            Label(label, systemImage: "person.2.fill")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.indigo.opacity(0.24), in: Capsule())
                                .foregroundStyle(groupInk)
                        }
                    }
                    .padding(.top, 2)
                }
            }

            // TASK-230/235: the pause-excluded figure keeps the label "Duration" — §5.1 only
            // forbids *wall* time being labelled simply that — and "Total" restores its pair. Those
            // are the two words the HUD already uses mid-ride, which is where a rider learns the
            // distinction; a single unlabelled figure was the defect.
            let distanceText = UnitFormatter.distance(meters: totalDistMeters, unit: unitSettings.unit)
            let durationText = formatDuration(duration)
            let averageText = usesPace
                ? UnitFormatter.pace(mps: avgSpeedMps, unit: unitSettings.unit)
                : UnitFormatter.speed(mps: avgSpeedMps, unit: unitSettings.unit)
            let peakText = usesPace
                ? UnitFormatter.pace(mps: aggregate.maxSpeedMps, unit: unitSettings.unit)
                : UnitFormatter.speed(mps: aggregate.maxSpeedMps, unit: unitSettings.unit)
            // The cell TASK-229 freed. Always rendered, never suppressed when it equals moving time:
            // a ride with no pause showing both figures equal is the fact, and it is what makes the
            // pair readable without a legend.
            let totalText = RideDurations.totalElapsedSeconds(for: ride).map(formatDuration)
                ?? LocalizationHelper.localized("Unknown")

            // TASK-252, shvm: the two gaps were near-identical, so a label read as ambiguously
            // belonging to the value above it or the one below. Proximity is the only thing
            // grouping a cell, so the label sits tight to its own value and the rows are pushed
            // apart — the pair reads as one unit, and the rows read as two.
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    statItem(title: "Distance", value: distanceText)
                    Spacer()
                    statItem(title: "Duration", value: durationText)
                    Spacer()
                    statItem(title: usesPace ? "Average Pace" : "Average Speed", value: averageText)
                }
                HStack {
                    statItem(title: usesPace ? "Best Pace" : "Max Speed", value: peakText)
                    if let elevation = ride.elevationGainMeters {
                        Spacer()
                        if ElevationGainStat.showsFigure(hasAltitudeData: rideHasAltitudeData) {
                            statItem(title: "Elevation Gain", value: formatElevation(elevation))
                        } else {
                            statItem(
                                title: "Elevation Gain",
                                value: ElevationGainStat.unavailableText,
                                accessibilityValue: LocalizationHelper.localized("Unknown")
                            )
                        }
                    }
                    Spacer()
                    statItem(title: "Total", value: totalText)
                }
            }
        }
        .padding(16)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }

    @ViewBuilder
    var recordingDetailsCard: some View {
        let aggregate = ride.aggregateSnapshot
        // TASK-253: the full recording. This card is a diagnostic about what the device captured,
        // so counting only the drawn window would make it lie about the thing it exists to report.
        let gapCount = pointCache.memoized("signalGaps", for: ride) { ChartAccessibility.signalGaps(points: allPoints).count }

        VStack(alignment: .leading, spacing: 16) {
            DisclosureGroup(isExpanded: $showRecordingDetails) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        statItem(title: "GPS Points", value: "\(aggregate.pointCount)")
                        statItem(title: "Max G-Force", value: String(format: "%.2f G", maxGForce))
                        statItem(title: "GPS signal gaps", value: "\(gapCount)")
                    }
                    Text(LocalizationHelper.syncStatusTitle(ride.isSynced ? "Synced" : "Unsynced"))
                        .font(.caption)
                        .foregroundColor(BrandColor.cardSecondaryText)
                }
                .padding(.top, 8)
            } label: {
                Text(LocalizationHelper.localized("Recording details"))
                    .font(.headline)
            }
        }
        .padding(20)
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(16)
    }
    
    @ViewBuilder
    func statItem(title: String, value: String, accessibilityValue: String? = nil) -> some View {
        // TASK-252: the reserved second label line stays. It is what TASK-240 added to stop a
        // wrapping label pushing its value out of line with its neighbours', and dropping it to
        // save height would re-open that defect in exactly the locales that exposed it.
        //
        // Zero spacing here is deliberate, not an oversight: the label and its value are one unit,
        // and the row gap above is what separates the units. The reserved second line already
        // supplies the optical breathing room a positive spacing would add.
        VStack(spacing: 0) {
            Text(LocalizationHelper.localized(title))
                .font(.caption2.weight(.semibold))
                .foregroundColor(BrandColor.cardSecondaryText)
                // TASK-240, Android parity. Two lines, always: without a reserved second line a
                // cell whose label wraps pushes its value out of line with its neighbours', and
                // the row reads as misaligned. Sizing for English is not enough — "GPS signal
                // gaps" is 27 characters in French, "Elevation Gain" 19 in Spanish.
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.center)
            Text(value)
                .font(.subheadline)
                .foregroundColor(.primary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LocalizationHelper.localized(title))
        .accessibilityValue(accessibilityValue ?? value)
    }

    private func formatElevation(_ meters: Double) -> String {
        UnitFormatter.elevation(meters: meters, unit: unitSettings.unit)
    }
    
    @ViewBuilder
    var actionButtons: some View {
        HStack {
            // Points, not the MapKit snapshot (SCOPE_1.8.9): the default Templates tab draws without a
            // map, so waiting on one hid Share offline and until the snapshot landed. Android's gate.
            if !(ride.points?.isEmpty ?? true) {
                Button(action: {
                    showImagePreview = true
                }) {
                    actionButton(icon: "square.and.arrow.up", text: "Share", color: BrandColor.primary)
                }
            }
            
            if let url = gpxURL {
                ShareLink(item: url) {
                    actionButton(icon: "arrow.down.doc", text: "GPX", color: BrandColor.primary)
                }
            }
            
            Button(action: {
                showDeleteConfirm = true
            }) {
                actionButton(icon: "trash", text: "Delete", color: BrandColor.destructive, textColor: BrandColor.destructiveText)
            }
            .disabled(isDeletingRide)
        }
        .padding(.horizontal)
        .sheet(isPresented: $showImagePreview) {
            ExportPreviewView(ride: ride, snapshotImage: snapshotImage)
        }
    }
    
    @ViewBuilder
    func actionButton(icon: String, text: String, color: Color, textColor: Color? = nil) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)
            Text(text)
                .font(.caption)
                .foregroundColor(textColor ?? color)   // adaptive for destructive labels
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LocalizationHelper.localized(text))
    }
    
    /// Up to this many samples the chart model is built inline; above it, in the background.
    static let syncChartModelLimit = 512

    /// The axis the chart draws for the "Show auto-pauses" toggle.
    private var activeChartModel: RideChartReadModel {
        showAutoPauses ? chartReadModel : chartReadModelAutoPausesHidden
    }

    /// The ride's chart model and its twin with auto-pauses hidden (the same model when it has none).
    nonisolated private static func buildChartModels(
        samples: [RideChartSample], rideStartMillis: Int64
    ) -> (shown: RideChartReadModel, hidden: RideChartReadModel) {
        let shown = RideChartReadModel.build(samples: samples, rideStartMillis: rideStartMillis)
        guard !shown.autoPauseIntervals.isEmpty else { return (shown, shown) }
        return (shown, RideChartReadModel.build(samples: samples, rideStartMillis: rideStartMillis, hideAutoPauses: true))
    }

    private func rebuildChartReadModel() {
        chartBuildTask?.cancel()
        chartBuildTask = nil
        let pts = sortedPoints
        cachedCumDistances = cumulativeDistancesFor(pts)
        rideHasAltitudeData = pts.isEmpty ? nil : ElevationGainStat.hasAltitudeData(pts.lazy.map(\.altitude))
        rebuildRunWalkCache(pts: pts)
        guard rideInspectionEnabled else {
            chartReadModel = .empty
            chartReadModelAutoPausesHidden = .empty
            chartModelPending = false
            return
        }
        let rideStartMs = Int64((ride.startTime.timeIntervalSince1970 * 1_000.0).rounded())
        let samples = RideChartReadModel.snapshotSamples(from: pts)
        if samples.count <= Self.syncChartModelLimit {
            let built = Self.buildChartModels(samples: samples, rideStartMillis: rideStartMs)
            chartReadModel = built.shown
            chartReadModelAutoPausesHidden = built.hidden
            chartModelPending = false
        } else {
            chartBuildTask = Task.detached(priority: .userInitiated) {
                let built = Self.buildChartModels(samples: samples, rideStartMillis: rideStartMs)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    chartReadModel = built.shown
                    chartReadModelAutoPausesHidden = built.hidden
                    chartModelPending = false
                }
            }
        }
    }

    private func rebuildRunWalkCache(pts: [GPSPoint]) {
        guard routeMarkersEnabled, RunWalkRouteOverlay.isEligible(ridePersona), !pts.isEmpty else {
            cachedDisplayRuns = []
            cachedOverviewClusters = []
            cachedZoomedClusters = []
            return
        }
        let runs = RideGaps.recordedRuns(pts, persona: ridePersona)
        cachedDisplayRuns = runs.compactMap { run in
            guard run.count >= 2 else { return nil }
            let rawCoords = run.map(\.coordinate)
            return RunWalkRouteOverlay.resolveDisplayPath(
                recordedCoordinates: RunWalkRouteOverlay.dejitterDisplayCoordinates(rawCoords),
                persona: ridePersona,
                isPathMatchingEnabled: pathMatchingEnabled
            )
        }
        let samples = RunWalkRouteOverlay.snapshotSamples(from: pts)
        let markers = RunWalkRouteOverlay.buildDistanceMarkers(
            samples: samples,
            imperial: unitSettings.unit == .imperial,
            authoritativeTotalDistanceMeters: ride.aggregateSnapshot.distanceMeters
        )
        cachedOverviewClusters = RunWalkRouteOverlay.clusterMarkers(markers, overviewScale: true)
        cachedZoomedClusters = RunWalkRouteOverlay.clusterMarkers(markers, overviewScale: false)
    }

    private func cumulativeDistancesFor(_ pts: [GPSPoint]) -> [Double] {
        guard !pts.isEmpty else { return [] }
        if ride.trackingAlgorithmVersion == 2 {
            var distance = 0.0
            return pts.map { point in
                if let checkpoint = point.cumulativeDistanceMeters, checkpoint.isFinite {
                    distance = max(distance, checkpoint)
                }
                return distance
            }
        }
        var distances = [Double](repeating: 0, count: pts.count)
        var totalDist = 0.0
        for i in 1..<pts.count {
            let p1 = CLLocation(latitude: pts[i-1].latitude, longitude: pts[i-1].longitude)
            let p2 = CLLocation(latitude: pts[i].latitude, longitude: pts[i].longitude)
            totalDist += p1.distance(from: p2)
            distances[i] = totalDist
        }
        return distances
    }

    private func formatDuration(_ timeInterval: TimeInterval) -> String {
        let totalSeconds = Int(timeInterval)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        } else {
            return String(format: "%02d:%02d:%02d", 0, minutes, seconds)
        }
    }
}
