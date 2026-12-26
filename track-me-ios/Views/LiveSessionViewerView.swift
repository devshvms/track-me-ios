import SwiftUI
import MapKit
import CoreLocation

/// TASK-368 / SCOPE_1.9.3: Native in-app Live Share Viewer.
/// Renders the rider's cyan breadcrumb polyline, green start pin, rotated heading cone, and live stats.
struct LiveSessionViewerView: View {
    let sessionId: String
    let onDismiss: () -> Void

    init(sessionId: String, onDismiss: @escaping () -> Void) {
        self.sessionId = sessionId
        self.onDismiss = onDismiss
        let cached = LiveSessionViewerRepository.getCachedSnapshot(sessionId: sessionId)
        _snapshot = State(initialValue: cached)
        _isLoading = State(initialValue: cached == nil)
        _hasCenteredInitially = State(initialValue: cached != nil)
        _hasRenderedLocationInitially = State(initialValue: cached != nil)
    }

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var unitSettings = UnitSettings.shared

    @State private var repository = LiveSessionViewerRepository()
    @State private var viewerId = "ios_\(UUID().uuidString)"
    @State private var snapshot: LiveSessionSnapshot?
    @State private var isExpiredOrMissing = false
    @State private var errorMessage: String?
    @State private var isLoading = true
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var isFollowingRider = true
    @State private var hasCenteredInitially = false
    @State private var lastFocusedCoordinate: CLLocationCoordinate2D? = nil
    @State private var hasRenderedLocationInitially = false
    @State private var nowDate = Date()
    @State private var refreshTrigger: Int = 0
    @State private var lastTrackedLowBattery: Int? = nil
    @State private var lastAnnouncedLowBattery: Int? = nil
    @State private var continuousHeading: Double? = nil
    @State private var stoppedSinceDate: Date? = nil
    @State private var isImperialOverride: Bool? = nil
    @State private var wasDisconnected = false
    @State private var hasAnnouncedStale = false
    @State private var hasAnnouncedEnded = false
    @State private var lastCameraCenter: CLLocationCoordinate2D? = nil
    @State private var lastUserInteractionDate: Date? = Date()
    @State private var consecutivePingFailures = 0
    @State private var lastPingSentDate: Date? = nil
    @State private var isPingInFlight = false
    /// TASK-474 (§14.1): the GPS button's view (A the host, B you, C both) and the watcher's own
    /// location, which only moves this camera and is never sent or stored.
    @State private var watchView: LiveWatchView = .host
    @State private var watcher = WatcherLocation()
    @State private var showLocationOff = false
    private var networkMonitor = NetworkMonitor.shared

    private var useMiles: Bool {
        isImperialOverride ?? (unitSettings.unit == .imperial)
    }

    private func toggleUnitSystem() {
        let nextUseMiles = !useMiles
        isImperialOverride = nextUseMiles
        unitSettings.set(nextUseMiles ? .imperial : .metric)
        let announcement = nextUseMiles
            ? LocalizationHelper.localized("Units changed to miles and mph")
            : LocalizationHelper.localized("Units changed to kilometers and km/h")
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }

    private let liveCyan = Color(red: 6.0 / 255.0, green: 182.0 / 255.0, blue: 212.0 / 255.0)
    private let startGreen = Color(red: 16.0 / 255.0, green: 185.0 / 255.0, blue: 129.0 / 255.0)
    private let finishRed = Color(red: 239.0 / 255.0, green: 68.0 / 255.0, blue: 68.0 / 255.0)

    private struct ViewerPollKey: Equatable {
        let sessionId: String
        let isSceneActive: Bool
        let refreshTrigger: Int
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                mapSection
                bottomTelemetryBar
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    headerTitle
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .fontWeight(.semibold)
                    }
                    .accessibilityLabel(LocalizationHelper.localized("Close"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        if let shareUrl = LiveSessionViewerRepository.buildShareUrl(
                            baseURL: "https://trackme.shvms.in",
                            sessionId: sessionId,
                            riderName: snapshot?.username
                        ) {
                            ShareLink(
                                item: shareUrl,
                                subject: Text(LocalizationHelper.localized("TrackMe Live Ride"))
                            ) {
                                Image(systemName: "square.and.arrow.up")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(liveCyan)
                            }
                            .accessibilityLabel(LocalizationHelper.localized("Share this live tracking session"))
                            .simultaneousGesture(TapGesture().onEnded {
                                TelemetryManager.shared.trackLiveShareViewerShareClicked(sessionId: sessionId)
                            })
                        }

                        Button(action: toggleUnitSystem) {
                            Text(useMiles ? "mph" : "km/h")
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(liveCyan.opacity(0.15))
                                .foregroundStyle(liveCyan)
                                .clipShape(Capsule())
                        }
                        .accessibilityLabel(useMiles
                            ? LocalizationHelper.localized("Active units: imperial. Tap to switch to metric.")
                            : LocalizationHelper.localized("Active units: metric. Tap to switch to imperial."))
                    }
                }
            }
        }
        .task(id: ViewerPollKey(sessionId: sessionId, isSceneActive: scenePhase == .active, refreshTrigger: refreshTrigger)) {
            guard scenePhase == .active else { return }
            if isExpiredOrMissing || snapshot?.isActive == false { return }
            await pollSessionLoop()
        }
        .onChange(of: networkMonitor.isConnected) { _, isConnected in
            if !isConnected {
                wasDisconnected = true
                UIAccessibility.post(notification: .announcement, argument: LocalizationHelper.localized("Network offline · Retrying automatically"))
            } else if wasDisconnected {
                wasDisconnected = false
                errorMessage = nil
                refreshTrigger += 1
                UIAccessibility.post(notification: .announcement, argument: LocalizationHelper.localized("Network reconnected · Updating location"))
            }
        }
    }

    private var headerTitle: some View {
        let titleText: String = {
            if let username = snapshot?.username {
                return LocalizationHelper.formatted("Watching %@", username)
            }
            return LocalizationHelper.localized("Loading live location…")
        }()
        return Text(titleText)
            .font(.headline)
            .lineLimit(1)
    }

    private var mapSection: some View {
        let rawCoordinates = snapshot?.path.map(\.coordinate) ?? []
        // CIE-038: RDP decimation prunes collinear jitter and caps GPU memory on long rides
        let coordinates = LiveSessionViewerRepository.decimateCoordinates(coordinates: rawCoordinates, epsilonMeters: 3.5, minPointsThreshold: 200)
        let currentCoordinate = snapshot?.lastLocation?.coordinate

        return ZStack {
            Map(position: $cameraPosition) {
                if coordinates.count >= 2 {
                    MapPolyline(coordinates: coordinates)
                        .stroke(liveCyan, lineWidth: 5)
                }

                if let start = rawCoordinates.first {
                    Annotation(LocalizationHelper.localized("Map Start"), coordinate: start) {
                        ZStack {
                            Circle()
                                .fill(Color.white)
                                .frame(width: 18, height: 18)
                                .shadow(radius: 2)
                            Circle()
                                .fill(startGreen)
                                .frame(width: 12, height: 12)
                        }
                    }
                }

                if let current = currentCoordinate {
                    let isEnded = snapshot?.isActive == false
                    let isRiderPaused = snapshot?.isRiderPaused == true && !isEnded
                    let speedStatus = LiveSessionViewerRepository.evaluateSpeedOrStopped(
                        speedKmh: snapshot?.lastLocation?.speedKmh,
                        stoppedSinceDate: stoppedSinceDate,
                        now: nowDate,
                        useMiles: useMiles
                    )
                    let isStationary = speedStatus.isStationary
                    let hasHeading = snapshot?.lastLocation?.headingDeg != nil && !isEnded && !isStationary && !isRiderPaused
                    let title: String = {
                        if isEnded {
                            if let dest = snapshot?.destination?.trimmingCharacters(in: .whitespacesAndNewlines), !dest.isEmpty {
                                return dest
                            }
                            return LocalizationHelper.localized("Destination")
                        }
                        return snapshot?.username ?? LocalizationHelper.localized("TrackMe Rider")
                    }()
                    Annotation(title, coordinate: current) {
                        if isEnded {
                            ZStack {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 22, height: 22)
                                    .shadow(radius: 2)
                                Circle()
                                    .fill(finishRed)
                                    .frame(width: 16, height: 16)
                                Image(systemName: "flag.fill")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        } else if isRiderPaused {
                            PausedDotMarker()
                        } else if hasHeading, let heading = snapshot?.lastLocation?.headingDeg {
                            HeadingConeMarker(headingDegrees: continuousHeading ?? heading, accentColor: liveCyan)
                        } else {
                            StationaryDotMarker(accentColor: liveCyan)
                        }
                    }
                }

                if watchView != .host, let you = watcher.coordinate {
                    Annotation(LocalizationHelper.localized("You"), coordinate: you) {
                        // WatchYou / WatchAll: the dot in a grey halo, a white "You" pill beside it.
                        ZStack {
                            Circle().fill(Color.gray.opacity(0.28)).frame(width: 40, height: 40)
                            Circle().fill(Color.white).frame(width: 18, height: 18).shadow(radius: 1)
                            Circle().fill(Color(red: 0.12, green: 0.16, blue: 0.23)).frame(width: 12, height: 12)
                        }
                        .overlay(alignment: .leading) {
                            Text(LocalizationHelper.localized("You"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.23))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.white))
                                .overlay(Capsule().stroke(Color.black.opacity(0.12), lineWidth: 1))
                                .fixedSize()
                                .offset(x: 42)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(LocalizationHelper.localized("You"))
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard)
            .onMapCameraChange(frequency: .onEnd) { context in
                lastCameraCenter = context.camera.centerCoordinate
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 10).onChanged { _ in
                    isFollowingRider = false
                    lastUserInteractionDate = Date()
                }
            )
            .onChange(of: watcher.fixCount) { _, _ in
                // B and C keep following the watcher as they move.
                if isFollowingRider, watchView != .host { moveCamera(to: watchView) }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, watchView != .host { watcher.start() } else if phase != .active { watcher.stop() }
            }
            .onDisappear { watcher.stop() }
            .overlay(alignment: .bottomTrailing) {
                if currentCoordinate != nil || coordinates.count >= 2 {
                    VStack(alignment: .trailing, spacing: 8) {
                        if coordinates.count >= 2 {
                            Button {
                                isFollowingRider = false
                                fitRouteCamera(coordinates: coordinates)
                            } label: {
                                Label(
                                    LocalizationHelper.localized("Fit route"),
                                    systemImage: "arrow.up.left.and.arrow.down.right"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                                .shadow(radius: 3)
                            }
                            .accessibilityLabel(LocalizationHelper.localized("Fit route"))
                            .accessibilityHint(LocalizationHelper.localized("Fits the entire route trail on the map"))
                        }
                        if currentCoordinate != nil {
                            locateButton
                        }
                    }
                    .padding(14)
                }
            }
            .overlay(alignment: .bottomLeading) {
                // Location off: A only, with the board's line. B and C: the privacy line.
                if showLocationOff || watchView != .host {
                    Text(LocalizationHelper.localized(showLocationOff ? "liveWatchLocationOff" : "liveWatchLocationNote"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.leading, 14)
                        .padding(.trailing, 84)
                        .padding(.bottom, 28)
                        .transition(.opacity)
                        .accessibilityAddTraits(.isStaticText)
                }
            }
            .task(id: showLocationOff) {
                guard showLocationOff else { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                showLocationOff = false
            }

            if isLoading && snapshot == nil {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(LocalizationHelper.localized("Loading live location…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            } else if isExpiredOrMissing || (snapshot != nil && snapshot?.isActive == false) {
                VStack {
                    Text(
                        snapshot?.stopReason
                            ?? snapshot?.endReason
                            ?? (snapshot?.isActive == false
                                ? LocalizationHelper.localized("The rider has ended this live trip.")
                                : LocalizationHelper.localized("This live sharing session has ended or expired."))
                    )
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(12)
                    Spacer()
                }
            } else if let errorMessage, snapshot == nil {
                VStack {
                    HStack(spacing: 12) {
                        Text(errorMessage)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                        Button {
                            refreshTrigger += 1
                        } label: {
                            Text(LocalizationHelper.localized("Retry"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.red)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(LocalizationHelper.localized("Retry"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.red.opacity(0.9), in: RoundedRectangle(cornerRadius: 12))
                    .padding(12)
                    .accessibilityElement(children: .combine)
                    Spacer()
                }
            } else if snapshot?.isActive == true && currentCoordinate == nil {
                VStack {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(LocalizationHelper.localized("Session live — waiting for first GPS signal…"))
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .padding(12)
                    Spacer()
                }
            } else if snapshot?.isActive == true && currentCoordinate != nil {
                activeViewerOverlays
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var activeViewerOverlays: some View {
        VStack(spacing: 8) {
            if !networkMonitor.isConnected {
                offlineToastPill
            } else if snapshot?.isStaleSignal(now: nowDate) == true {
                staleSignalOverlay
            } else if errorMessage != nil {
                reconnectingOverlay
            } else if snapshot?.isRiderPaused == true {
                pausedOverlay(isAutoPause: snapshot?.effectivePauseReason == "auto")
            }

            if let rawBattery = snapshot?.lastLocation?.batteryLevel,
               let battery = LiveSessionViewerRepository.clampBatteryLevel(rawBattery),
               battery <= 15 {
                lowBatteryOverlay(battery: battery)
            }

            Spacer()
        }
        .padding(12)
    }

    private func pausedOverlay(isAutoPause: Bool) -> some View {
        let slateTint = Color(red: 100.0 / 255.0, green: 116.0 / 255.0, blue: 139.0 / 255.0)
        let message = isAutoPause
            ? LocalizationHelper.localized("Rider is auto-paused while stationary · Route resumes on movement")
            : LocalizationHelper.localized("Rider paused live tracking")
        return HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(slateTint)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(slateTint.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }

    private var offlineToastPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.red)
            Text(LocalizationHelper.localized("Network offline · Retrying automatically"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule().stroke(Color.secondary.opacity(0.3), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LocalizationHelper.localized("Network offline · Retrying automatically"))
    }

    private var staleSignalOverlay: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
            Text(LocalizationHelper.localized("Signal paused · Waiting for rider GPS"))
                .font(.caption.weight(.medium))
            Button {
                refreshTrigger += 1
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizationHelper.localized("Retry"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.red.opacity(0.5), lineWidth: 1)
        )
    }

    private var reconnectingOverlay: some View {
        HStack(spacing: 8) {
            Text(LocalizationHelper.localized("Connection slow — retrying…"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Button {
                refreshTrigger += 1
            } label: {
                Text(LocalizationHelper.localized("Retry"))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LocalizationHelper.localized("Retry"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.92), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LocalizationHelper.formatted("%@ %@", LocalizationHelper.localized("Connection slow — retrying…"), LocalizationHelper.localized("Retry")))
    }

    private func lowBatteryOverlay(battery: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "battery.25")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
            Text(LocalizationHelper.formatted("Rider battery low (%lld%%) · Signal may pause if phone powers off", Int64(battery)))
                .font(.caption.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.red.opacity(0.5), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var bottomTelemetryBar: some View {
        let lastLoc = snapshot?.lastLocation
        let isEnded = snapshot?.isActive == false
        let active = snapshot?.isActive == true
        let isRiderPaused = snapshot?.isRiderPaused == true && !isEnded
        let riderPauseReason = snapshot?.effectivePauseReason
        let isStale = snapshot?.isStaleSignal(now: nowDate) == true
        let isDelayed = active && !isRiderPaused && !isStale && LiveSessionViewerRepository.isDelayedUpdate(
            powerSaveMode: lastLoc?.powerSaveMode == true,
            timestampIso: lastLoc?.timestampIso,
            now: nowDate
        )
        let destinationText = snapshot?.destination?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDestination = destinationText.map { !$0.isEmpty } ?? false
        let ageSeconds = isEnded ? nil : LiveSessionViewerRepository.ageSeconds(timestampIso: lastLoc?.timestampIso, now: nowDate)
        let deadlineStatus = active ? snapshot?.deadlineStatus(now: nowDate) : nil

        return VStack(alignment: .leading, spacing: 8) {
            // Row 1: Status pills (LIVE/ENDED/PAUSED + Signal paused/Delayed) + Freshness/End reason
            HStack(spacing: 6) {
                if snapshot != nil || isExpiredOrMissing {
                    primaryStatusPill(
                        active: active,
                        isRiderPaused: isRiderPaused,
                        pauseReason: riderPauseReason
                    )
                }

                if isStale {
                    Text(LocalizationHelper.localized("Signal paused"))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.red.opacity(0.16), in: Capsule())
                        .foregroundStyle(.red)
                        .accessibilityLabel(LocalizationHelper.localized("GPS signal paused, waiting for rider location"))
                } else if isDelayed {
                    Text(LocalizationHelper.localized("Delayed"))
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                        .foregroundStyle(.orange)
                        .accessibilityLabel(LocalizationHelper.localized("Location updates delayed"))
                }

                Spacer(minLength: 8)

                if isEnded {
                    let stopReasonText = snapshot?.stopReason ?? snapshot?.endReason ?? LocalizationHelper.localized("The rider has ended this live trip.")
                    HStack(spacing: 4) {
                        Image(systemName: "flag.checkered")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(stopReasonText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                } else if let ageSeconds {
                    let ageLabel = ageSeconds < 60 ? "\(ageSeconds)s" : "\(ageSeconds / 60)m"
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(LocalizationHelper.formatted("Updated %@", ageLabel))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            // Optional Route Context Line: Destination + Deadline
            if hasDestination || deadlineStatus != nil {
                HStack(spacing: 8) {
                    if let destinationText, !destinationText.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "flag.fill")
                                .font(.caption2)
                                .foregroundStyle(liveCyan)
                            Text(destinationText)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(LocalizationHelper.formatted("Destination: %@", destinationText))
                    }

                    Spacer(minLength: 8)

                    if let deadline = deadlineStatus {
                        let deadlineLabel = deadline.isOverdue
                            ? LocalizationHelper.formatted("Overdue · Expected by %@", deadline.timeFormatted)
                            : LocalizationHelper.formatted("Expected by %@", deadline.timeFormatted)
                        let deadlineColor: Color = deadline.isOverdue ? Color.orange : Color.indigo
                        let deadlineBg: Color = deadline.isOverdue ? Color.orange.opacity(0.15) : Color.indigo.opacity(0.12)

                        HStack(spacing: 4) {
                            Image(systemName: deadline.isOverdue ? "exclamationmark.triangle.fill" : "clock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(deadlineColor)
                            Text(deadlineLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(deadlineColor)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(deadlineBg, in: Capsule())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(deadlineLabel)
                    }
                }
            }

            // Row 2: Full-width unclipped telemetry grid (no horizontal scroll, no buttons competing)
            telemetryMetricsGrid(
                lastLoc: lastLoc,
                isEnded: isEnded,
                isRiderPaused: isRiderPaused,
                pauseReason: riderPauseReason
            )

            // Row 3: Full-width viewer actions (Directions + Open in browser; Share lives once in toolbar)
            telemetryActionsRow(lastLoc: lastLoc)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    @ViewBuilder
    private func telemetryMetricsGrid(
        lastLoc: LiveViewerLastLocation?,
        isEnded: Bool,
        isRiderPaused: Bool,
        pauseReason: String?
    ) -> some View {
        let speedStatus = LiveSessionViewerRepository.evaluateSpeedOrStopped(
            speedKmh: lastLoc?.speedKmh,
            stoppedSinceDate: stoppedSinceDate,
            now: nowDate,
            useMiles: useMiles
        )
        let speedText = speedStatus.displayText
        let totalDistance = snapshot?.totalDistanceMeters ?? 0.0
        let elapsedSec = LiveSessionViewerRepository.computeElapsedSeconds(startedAt: snapshot?.startedAt, endedAt: snapshot?.endedAt, now: nowDate) ?? 0
        let avgSpeed = LiveSessionViewerRepository.computeAverageSpeed(distanceMeters: totalDistance, durationSeconds: Double(elapsedSec), useMiles: useMiles)
        let avgSpeedStr = LiveSessionViewerRepository.formatAverageSpeed(averageSpeed: avgSpeed, useMiles: useMiles)
        let durationText = snapshot?.formatDuration(now: nowDate) ?? "0m"
        let distanceText = UnitFormatter.distance(
            meters: totalDistance,
            unit: useMiles ? .imperial : .metric,
            decimals: 1
        )
        let clampedBattery: Int? = lastLoc?.batteryLevel.flatMap { LiveSessionViewerRepository.clampBatteryLevel($0) }
        let hasEndedAvgSpeed = isEnded && avgSpeedStr != nil
        let pausedBadgeLabel = pauseReason == "auto"
            ? LocalizationHelper.localized("Auto-paused")
            : LocalizationHelper.localized("Ride paused")
        let pausedBadgeA11y = pauseReason == "auto"
            ? LocalizationHelper.localized("Rider auto-paused while stationary")
            : LocalizationHelper.localized("Rider paused live tracking")
        let endedSpeedLabel: String? = isEnded ? avgSpeedStr.map { "\(LocalizationHelper.localized("Average Speed")): \($0)" } : nil
        let speedValue: String = isRiderPaused ? pausedBadgeLabel : (endedSpeedLabel ?? speedText)
        let speedIconName = isRiderPaused
            ? "pause.circle.fill"
            : (hasEndedAvgSpeed ? "gauge.with.dots.needle.bottom.50percent" : "speedometer")
        let speedIconColor: Color = isRiderPaused ? .secondary : liveCyan
        let unitSuffix = useMiles
            ? LocalizationHelper.localized("Active units: imperial. Tap to switch to metric.")
            : LocalizationHelper.localized("Active units: metric. Tap to switch to imperial.")
        let speedA11y = isRiderPaused
            ? pausedBadgeA11y
            : (hasEndedAvgSpeed
                ? "\(speedValue). \(unitSuffix)"
                : "\(speedStatus.a11yText). \(unitSuffix)")
        let durationA11y = LocalizationHelper.formatted("Duration: %@", durationText)
        let distanceA11y = "\(LocalizationHelper.formatted("Distance: %@", distanceText)). \(unitSuffix)"
        let cellBg = Color(uiColor: .tertiarySystemGroupedBackground)

        let speedTextColor: Color = isRiderPaused ? .secondary : .primary
        let speedTapAction: (() -> Void)? = isRiderPaused ? nil : { toggleUnitSystem() }
        let distanceTapAction: (() -> Void)? = { toggleUnitSystem() }

        if let battery = clampedBattery {
            let isLowBattery = battery <= 15
            let batteryColor: Color = isLowBattery ? .red : .secondary
            let batteryTextColor: Color = isLowBattery ? .red : .primary
            let batteryWeight: Font.Weight = isLowBattery ? .bold : .semibold
            let batteryIconName: String = isLowBattery
                ? "battery.25"
                : (lastLoc?.powerSaveMode == true ? "battery.50" : "battery.100")
            let batteryA11y = isLowBattery
                ? LocalizationHelper.formatted("Rider battery low: %lld percent", Int64(battery))
                : LocalizationHelper.formatted("Rider battery: %lld percent", Int64(battery))

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    telemetryMetricCell(
                        systemImage: speedIconName,
                        text: speedValue,
                        accessibilityText: speedA11y,
                        iconColor: speedIconColor,
                        textColor: speedTextColor,
                        weight: .bold,
                        cellBg: cellBg,
                        onTap: speedTapAction
                    )
                    telemetryMetricCell(
                        systemImage: "timer",
                        text: durationText,
                        accessibilityText: durationA11y,
                        iconColor: liveCyan,
                        cellBg: cellBg
                    )
                }

                HStack(spacing: 8) {
                    telemetryMetricCell(
                        systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                        text: distanceText,
                        accessibilityText: distanceA11y,
                        iconColor: liveCyan,
                        cellBg: cellBg,
                        onTap: distanceTapAction
                    )
                    telemetryMetricCell(
                        systemImage: batteryIconName,
                        text: "\(battery)%",
                        accessibilityText: batteryA11y,
                        iconColor: batteryColor,
                        textColor: batteryTextColor,
                        weight: batteryWeight,
                        cellBg: cellBg
                    )
                }
            }
        } else {
            HStack(spacing: 8) {
                telemetryMetricCell(
                    systemImage: speedIconName,
                    text: speedValue,
                    accessibilityText: speedA11y,
                    iconColor: speedIconColor,
                    textColor: speedTextColor,
                    weight: .bold,
                    cellBg: cellBg,
                    onTap: speedTapAction
                )
                telemetryMetricCell(
                    systemImage: "timer",
                    text: durationText,
                    accessibilityText: durationA11y,
                    iconColor: liveCyan,
                    cellBg: cellBg
                )
                telemetryMetricCell(
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    text: distanceText,
                    accessibilityText: distanceA11y,
                    iconColor: liveCyan,
                    cellBg: cellBg,
                    onTap: distanceTapAction
                )
            }
        }
    }

    private func telemetryActionsRow(lastLoc: LiveViewerLastLocation?) -> some View {
        HStack(spacing: 8) {
            if let coord = lastLoc?.coordinate,
               let navUrl = LiveSessionViewerRepository.buildDirectionsUrl(
                   lat: coord.latitude,
                   lng: coord.longitude,
                   provider: "apple_maps"
               ) {
                Button {
                    openURL(navUrl)
                    TelemetryManager.shared.trackLiveShareDirectionsClicked(
                        sessionId: sessionId,
                        provider: "apple_maps"
                    )
                } label: {
                    Label(
                        LocalizationHelper.localized("Directions"),
                        systemImage: "arrow.triangle.turn.up.right.diamond"
                    )
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(LocalizationHelper.localized("Directions"))
            }

            Button {
                let riderName = snapshot?.username.trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = LiveSessionViewerRepository.buildShareUrl(baseURL: APIConfig.baseURL, sessionId: sessionId, riderName: riderName) ?? URL(string: "\(APIConfig.baseURL)/live/\(sessionId)") {
                    openURL(url)
                }
            } label: {
                Label(
                    LocalizationHelper.localized("Open in browser"),
                    systemImage: "safari"
                )
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(LocalizationHelper.localized("Open in browser"))
            .accessibilityHint(LocalizationHelper.localized("Opens this live tracking session in Safari"))
        }
    }

    private func primaryStatusPill(
        active: Bool,
        isRiderPaused: Bool,
        pauseReason: String?
    ) -> some View {
        let iconName = isRiderPaused ? "pause.circle.fill" : "antenna.radiowaves.left.and.right"
        let pillText: String
        if isRiderPaused {
            pillText = pauseReason == "auto"
                ? LocalizationHelper.localized("Auto-paused")
                : LocalizationHelper.localized("Ride paused")
        } else {
            pillText = active
                ? LocalizationHelper.localized("LIVE")
                : LocalizationHelper.localized("ENDED")
        }
        let pillBg: Color = (active && !isRiderPaused) ? liveCyan.opacity(0.16) : Color(uiColor: .secondarySystemFill)
        let pillFg: Color = (active && !isRiderPaused) ? liveCyan : .secondary
        let a11yText: String
        if isRiderPaused {
            a11yText = pauseReason == "auto"
                ? LocalizationHelper.localized("Rider auto-paused while stationary")
                : LocalizationHelper.localized("Rider paused live tracking")
        } else {
            a11yText = pillText
        }

        return HStack(spacing: 4) {
            Image(systemName: iconName)
                .font(.caption2.weight(.bold))
            Text(pillText)
                .font(.caption2.weight(.bold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(pillBg, in: Capsule())
        .foregroundStyle(pillFg)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(a11yText)
    }

    @ViewBuilder
    private func telemetryMetricCell(
        systemImage: String,
        text: String,
        accessibilityText: String,
        iconColor: Color,
        textColor: Color = .primary,
        weight: Font.Weight = .semibold,
        cellBg: Color,
        onTap: (() -> Void)? = nil
    ) -> some View {
        let cell = HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(iconColor)
            Text(text)
                .font(.subheadline.weight(weight))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(cellBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        if let onTap {
            Button(action: onTap) {
                cell
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
        } else {
            cell
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(accessibilityText)
        }
    }

    // MARK: TASK-474 GPS button (A the host → B you → C both → A)

    private var hostName: String? {
        guard let name = snapshot?.username.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty, name != "TrackMe Rider" else { return nil }
        return name
    }

    private var locateButton: some View {
        Button(action: tapLocate) {
            ZStack {
                Image(systemName: watchView == .both ? "dot.viewfinder" : "scope")
                    .font(.system(size: 22, weight: .semibold))
                if watchView == .you {
                    Circle().frame(width: 7, height: 7)
                }
            }
            .foregroundStyle(watchView == .host ? Color.primary : liveCyan)
            .frame(width: 52, height: 52)
            .background(Circle().fill(.regularMaterial))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LiveWatchCamera.accessibilityLabel(current: watchView, access: watcher.access,
                                                               hostName: hostName))
    }

    private func tapLocate() {
        isFollowingRider = true
        lastUserInteractionDate = Date()
        if LiveWatchCamera.needsPermissionPrompt(from: watchView, access: watcher.access) {
            Task { advanceWatchView(access: await watcher.requestAccess()) }
        } else {
            advanceWatchView(access: watcher.access)
        }
    }

    private func advanceWatchView(access: LiveWatchLocationAccess) {
        let next = LiveWatchCamera.next(after: watchView, access: access)
        showLocationOff = access == .denied
        watchView = next
        TelemetryManager.shared.trackLiveRide(LiveRideTelemetry.watchLocate(view: next, access: access))
        if next == .host { watcher.stop() } else { watcher.start() }
        moveCamera(to: next)
    }

    /// Moves to a view's region; with no fix yet (B before the first one) the camera waits.
    private func moveCamera(to view: LiveWatchView) {
        guard let region = LiveWatchCamera.region(for: view, host: snapshot?.lastLocation?.coordinate,
                                                  you: watcher.coordinate) else { return }
        lastCameraCenter = region.center
        if reduceMotion {
            cameraPosition = .region(region)
        } else {
            withAnimation(.easeInOut(duration: 0.45)) { cameraPosition = .region(region) }
        }
    }

    private func focusCamera(on coordinate: CLLocationCoordinate2D) {
        lastCameraCenter = coordinate
        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
        )
        if reduceMotion {
            cameraPosition = .region(region)
        } else {
            withAnimation(.easeInOut(duration: 0.45)) {
                cameraPosition = .region(region)
            }
        }
    }

    private func fitRouteCamera(coordinates: [CLLocationCoordinate2D]) {
        guard !coordinates.isEmpty else { return }
        lastUserInteractionDate = Date()
        var minLat = coordinates[0].latitude
        var maxLat = coordinates[0].latitude
        var minLng = coordinates[0].longitude
        var maxLng = coordinates[0].longitude

        for coord in coordinates {
            minLat = min(minLat, coord.latitude)
            maxLat = max(maxLat, coord.latitude)
            minLng = min(minLng, coord.longitude)
            maxLng = max(maxLng, coord.longitude)
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2.0,
            longitude: (minLng + maxLng) / 2.0
        )
        lastCameraCenter = center
        let latDelta = max(0.004, (maxLat - minLat) * 1.35)
        let lngDelta = max(0.004, (maxLng - minLng) * 1.35)

        let region = MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lngDelta)
        )
        if reduceMotion {
            cameraPosition = .region(region)
        } else {
            withAnimation(.easeInOut(duration: 0.45)) {
                cameraPosition = .region(region)
            }
        }
    }

    private func pollSessionLoop() async {
        TelemetryManager.shared.trackLiveShareViewed(sessionId: sessionId, surface: "in_app_viewer")
        var consecutiveErrors = 0
        consecutivePingFailures = 0
        lastPingSentDate = nil
        isPingInFlight = false
        // Clear stale connection error on initial/foreground start so fresh poll runs cleanly (CIE-027)
        errorMessage = nil
        while !Task.isCancelled {
            nowDate = Date()
            let pollStart = Date()
            let result = await repository.fetchSnapshot(sessionId: sessionId)
            let pollLatencyMs = LiveSessionViewerRepository.computePollLatencyMs(startTime: pollStart, endTime: Date())
            var nextSleepSeconds: Double = 5.0
            switch result {
            case .success(let fetched):
                if LiveSessionViewerRepository.shouldSampleViewerHealth() {
                    TelemetryManager.shared.trackLiveShareViewerHealthSampled(
                        sessionId: sessionId,
                        pollLatencyMs: pollLatencyMs,
                        statusCode: 200,
                        isActive: fetched.isActive,
                        hasLocation: fetched.lastLocation != nil,
                        batteryLevel: fetched.lastLocation?.batteryLevel.flatMap { LiveSessionViewerRepository.clampBatteryLevel($0) },
                        pointCount: fetched.path.count
                    )
                }
                consecutiveErrors = 0
                snapshot = fetched
                isExpiredOrMissing = false
                errorMessage = nil
                isLoading = false
                let lastLoc = fetched.lastLocation
                let locDate = LiveSessionViewerRepository.parseTimestamp(lastLoc?.timestampIso)
                stoppedSinceDate = LiveSessionViewerRepository.computeStoppedSinceDate(
                    speedKmh: lastLoc?.speedKmh,
                    previousStoppedSinceDate: stoppedSinceDate,
                    lastLocationDate: locDate,
                    now: nowDate
                )
                if !hasRenderedLocationInitially, fetched.lastLocation != nil {
                    hasRenderedLocationInitially = true
                    TelemetryManager.shared.trackLiveShareLocationRendered(
                        sessionId: sessionId,
                        pathPoints: fetched.path.count,
                        hasHeading: fetched.lastLocation?.headingDeg != nil,
                        isStopped: !fetched.isActive
                    )
                }
                if let rawBattery = fetched.lastLocation?.batteryLevel,
                   let battery = LiveSessionViewerRepository.clampBatteryLevel(rawBattery),
                   battery <= 15,
                   fetched.isActive {
                    if LiveSessionViewerRepository.shouldAnnounceLowBattery(
                        previousBattery: lastAnnouncedLowBattery,
                        newBattery: battery
                    ) {
                        lastAnnouncedLowBattery = battery
                        let alertMessage = LocalizationHelper.formatted("Rider battery low (%lld%%) · Signal may pause if phone powers off", Int64(battery))
                        UIAccessibility.post(notification: .announcement, argument: alertMessage)
                    }
                    if lastTrackedLowBattery != battery {
                        lastTrackedLowBattery = battery
                        TelemetryManager.shared.trackLiveShareViewerLowBattery(sessionId: sessionId, batteryLevel: battery)
                    }
                }

                // TASK-474 (§14.1): dragging the map stops following until the next GPS tap, so
                // CIE-040's 20 s auto-resume no longer runs here.

                let isBackground = scenePhase != .active
                let throttle = LiveSessionViewerRepository.evaluateSpectatorThrottleState(
                    isTripEnded: !fetched.isActive,
                    isBackground: isBackground,
                    lastInteractionDate: lastUserInteractionDate,
                    now: nowDate,
                    riderPowerSave: fetched.lastLocation?.powerSaveMode ?? false,
                    riderBatteryLevel: fetched.lastLocation?.batteryLevel,
                    basePollSeconds: 5.0,
                    inactivityThresholdSeconds: 300.0
                )

                if let coordinate = fetched.lastLocation?.coordinate,
                   watchView == .host || !hasCenteredInitially,
                   isFollowingRider || !hasCenteredInitially {
                    let shouldAnimate = (!hasCenteredInitially || LiveSessionViewerRepository.shouldAnimateCamera(
                        from: lastFocusedCoordinate,
                        to: coordinate
                    )) && throttle.shouldAnimateMap
                    if shouldAnimate {
                        lastFocusedCoordinate = coordinate
                        focusCamera(on: coordinate)
                        hasCenteredInitially = true
                    }
                } else if watchView == .both, isFollowingRider {
                    moveCamera(to: .both)
                }
                let speedStatus = LiveSessionViewerRepository.evaluateSpeedOrStopped(
                    speedKmh: lastLoc?.speedKmh,
                    stoppedSinceDate: stoppedSinceDate,
                    now: nowDate,
                    useMiles: useMiles
                )
                if !fetched.isRiderPaused, let heading = fetched.lastLocation?.headingDeg {
                    if continuousHeading == nil {
                        continuousHeading = heading
                    } else if LiveSessionViewerRepository.shouldUpdateBearing(
                        currentBearing: continuousHeading,
                        targetBearing: heading,
                        isStationary: speedStatus.isStationary
                    ) {
                        continuousHeading = LiveSessionViewerRepository.computeContinuousAngle(current: continuousHeading, target: heading)
                    }
                }
                if fetched.isActive,
                   !isPingInFlight,
                   !LiveSessionViewerRepository.shouldSkipPresencePing(
                       consecutiveFetchFailures: consecutiveErrors,
                       isOnline: networkMonitor.isConnected
                   ) {
                    let pingDelay = LiveSessionViewerRepository.computeViewerPingDelaySeconds(
                        consecutivePingFailures: consecutivePingFailures,
                        isLowDataMode: false,
                        isBackground: isBackground,
                        isViewerIdle: throttle.isInactive
                    )
                    let pingNow = Date()
                    let isPingDue = lastPingSentDate.map { pingNow.timeIntervalSince($0) >= pingDelay } ?? true
                    if isPingDue {
                        isPingInFlight = true
                        let pingRepo = repository
                        let activeSessionId = sessionId
                        let activeViewerId = viewerId
                        Task { @MainActor in
                            let ok = await pingRepo.sendViewerPing(sessionId: activeSessionId, viewerId: activeViewerId)
                            isPingInFlight = false
                            lastPingSentDate = Date()
                            if ok {
                                consecutivePingFailures = 0
                            } else {
                                consecutivePingFailures += 1
                            }
                        }
                    }
                }
                let isStale = fetched.isStaleSignal(now: nowDate)
                if isStale && !hasAnnouncedStale {
                    hasAnnouncedStale = true
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: LocalizationHelper.localized("Signal paused · Waiting for rider GPS")
                    )
                } else if !isStale && hasAnnouncedStale {
                    hasAnnouncedStale = false
                }
                if !fetched.isActive {
                    if !hasAnnouncedEnded {
                        hasAnnouncedEnded = true
                        let elapsedSec = LiveSessionViewerRepository.computeElapsedSeconds(startedAt: fetched.startedAt, endedAt: fetched.endedAt, now: nowDate) ?? 0
                        let summary = LiveSessionViewerRepository.formatConcludedSummary(
                            stopReason: fetched.stopReason ?? fetched.endReason,
                            totalDistanceMeters: fetched.totalDistanceMeters,
                            durationSeconds: Double(elapsedSec),
                            useMiles: useMiles
                        )
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: summary.a11yText
                        )
                    }
                    return
                }
                nextSleepSeconds = throttle.pollDelaySeconds
            case .notFoundOrExpired:
                if consecutiveErrors == 0 {
                    TelemetryManager.shared.trackLiveShareViewerErrorLogged(
                        sessionId: sessionId,
                        errorCode: "not_found_or_expired",
                        statusCode: 404
                    )
                }
                isExpiredOrMissing = true
                isLoading = false
                if !hasAnnouncedEnded {
                    hasAnnouncedEnded = true
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: LocalizationHelper.localized("This live sharing session has ended or expired.")
                    )
                }
                return
            case .error(let msg):
                if consecutiveErrors == 0 {
                    let errCode = LiveSessionViewerRepository.classifyViewerError(statusCode: nil, errorMessage: msg)
                    TelemetryManager.shared.trackLiveShareViewerErrorLogged(
                        sessionId: sessionId,
                        errorCode: errCode,
                        statusCode: 0
                    )
                }
                consecutiveErrors += 1
                errorMessage = msg
                isLoading = false
                nextSleepSeconds = LiveSessionViewerRepository.computeViewerBackoffSeconds(consecutiveErrors: consecutiveErrors)
            }
            let sleepNanos = UInt64(nextSleepSeconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: sleepNanos)
        }
    }
}

private struct HeadingConeMarker: View {
    let headingDegrees: Double
    let accentColor: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // Directional translucency cone rotated to rider heading (0 = North, clockwise).
            ConeTriangle()
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.36), accentColor.opacity(0.04)],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                )
                .frame(width: 44, height: 38)
                .offset(y: -19)
                .rotationEffect(.degrees(headingDegrees))

            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(radius: 2)

            Circle()
                .fill(accentColor)
                .frame(width: 16, height: 16)

            Image(systemName: "location.north.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(headingDegrees))
        }
        .frame(width: 72, height: 72)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: headingDegrees)
    }
}

private struct ConeTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

private struct StationaryDotMarker: View {
    let accentColor: Color

    var body: some View {
        ZStack {
            // Subtle translucent pulse ring
            Circle()
                .fill(accentColor.opacity(0.22))
                .frame(width: 32, height: 32)

            // White halo ring
            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(radius: 2)

            // Solid cyan center dot
            Circle()
                .fill(accentColor)
                .frame(width: 16, height: 16)
        }
        .frame(width: 44, height: 44)
    }
}

private struct PausedDotMarker: View {
    private let pausedSlateFill = Color(red: 148.0 / 255.0, green: 163.0 / 255.0, blue: 184.0 / 255.0)
    private let pausedSlateBorder = Color(red: 71.0 / 255.0, green: 85.0 / 255.0, blue: 105.0 / 255.0)

    var body: some View {
        ZStack {
            Circle()
                .fill(pausedSlateFill.opacity(0.24))
                .frame(width: 34, height: 34)

            Circle()
                .fill(Color.white)
                .frame(width: 22, height: 22)
                .shadow(radius: 2)

            Circle()
                .fill(pausedSlateFill)
                .frame(width: 16, height: 16)

            Circle()
                .stroke(pausedSlateBorder, lineWidth: 2)
                .frame(width: 16, height: 16)
        }
        .frame(width: 44, height: 44)
    }
}
