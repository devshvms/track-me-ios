import Combine
import SwiftUI

// TASK-456 (1.9.8 spike, draft only): the Gamified Home (SCOPE_1.9.8 §6), the World with the
// HUD over it. It owns the World's controller: created when Gamified first shows, released when
// the screen goes (WorldHostView pauses and resumes it with the app and the screen). HomeView
// passes in its own Start control and activity chip unchanged, so recording starts exactly as
// it does in Classic.

extension WorldInitOptions {
    /// The app's init for the World: app language, TASK-460 strings, the bundled checkpoints.
    /// Nil when the checkpoints are missing from the bundle; the host then shows the 2.5D image.
    static func forApp(reduceMotion: Bool, displayScale: CGFloat, bundle: Bundle = .main,
                       localeCode: String? = nil) -> WorldInitOptions? {
        guard let url = bundle.url(forResource: "world-checkpoints-v1", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        let code = localeCode ?? LocalizationHelper.selectedLanguageCode
        return WorldInitOptions(
            dpr: Double(min(max(displayScale, 1), 3)),
            quality: .auto,
            reduceMotion: reduceMotion,
            lang: code,
            strings: WorldStrings.forWorld(localeCode: code),
            data: data
        )
    }
}

/// What Home knows that the World and its HUD show.
struct WorldHomeModel: Equatable {
    var content: WorldHudContent
    /// Total moving minutes, any trip mode: where the rider stands in the world.
    var minutes: Int
    var lastTrip: WorldTripPostcard?
    var weekLines: [String]
    var topCard: WorldTopCard?
}

/// This week's numbers, as Classic Home's This week card has them.
struct WorldWeekNumbers: Equatable {
    var trips: Int
    var distanceMeters: Double
    var activeMillis: Int64
}

/// The latest trip, as Classic Home's dashboard has it.
struct WorldLastTrip: Equatable {
    var persona: RidePersona
    var distanceMeters: Double
    var startedAt: Date
}

extension WorldHomeModel {
    /// Built from what Classic Home already shows: the Moving level's minutes (the world's levels
    /// are today's thresholds) and this week's trips against the catalog's default goal.
    /// - The This week postcard: this week's distance and moving time, in Classic's own formats.
    /// - The Last trip postcard needs its TASK-460 kicker (`hud_last_trip_kicker`, "Last trip · %1$@",
    ///   the weekday). With no kicker it doesn't show: no invented text.
    static func make(gamificationMillis: Int64, week: WorldWeekNumbers, weekGoal: Int? = nil,
                     lastTrip: WorldLastTrip?,
                     unit: UnitSystem, catalog: WorldCatalog, lastTripKickerFormat: String? = nil,
                     topCard: WorldTopCard? = nil,
                     localeCode: String? = nil, calendar: Calendar = .current) -> WorldHomeModel {
        let minutes = Int(max(0, gamificationMillis) / 60_000)
        let resolvedGoal = min(
            max(weekGoal ?? catalog.weeklyGoal.default, catalog.weeklyGoal.min),
            catalog.weeklyGoal.max
        )
        let content = WorldHudContent(progress: catalog.progress(atMinutes: Double(minutes)), catalog: catalog,
                                      weekDone: week.trips, weekGoal: resolvedGoal,
                                      localeCode: localeCode)
        let weekLines = [
            UnitFormatter.distance(meters: max(0, week.distanceMeters), unit: unit, decimals: 1),
            dashboardDuration(week.activeMillis),
        ]
        let postcard = lastTrip.flatMap { trip in
            lastTripKickerFormat.map {
                WorldTripPostcard.make(trip, kickerFormat: $0, unit: unit, localeCode: localeCode, calendar: calendar)
            }
        }
        return WorldHomeModel(content: content, minutes: minutes, lastTrip: postcard, weekLines: weekLines, topCard: topCard)
    }
}

extension WorldTripPostcard {
    /// "Last trip · Sun" over "Walk · 3.2 km"; VoiceOver reads "Walk, 3.2 km, Sunday".
    static func make(_ trip: WorldLastTrip, kickerFormat: String, unit: UnitSystem,
                     localeCode: String? = nil, calendar: Calendar = .current) -> WorldTripPostcard {
        let locale = Locale(identifier: localeCode ?? LocalizationHelper.selectedLanguageCode)
        func weekday(_ format: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(format)
            return formatter.string(from: trip.startedAt)
        }
        let activity = LocalizationHelper.localized(trip.persona.displayName, localeCode: localeCode)
        let distance = UnitFormatter.distance(meters: max(0, trip.distanceMeters), unit: unit, decimals: 1)
        return WorldTripPostcard(
            kicker: String(format: kickerFormat, locale: locale, weekday("EEE")),
            title: "\(activity) · \(distance)",
            accessibilityLabel: "\(activity), \(distance), \(weekday("EEEE"))"
        )
    }
}

/// The calls the screen makes to the World when it starts and when Home's numbers change.
enum WorldHomeSync {
    static func commands(minutes: Int, now: Date, locale: Locale = .current,
                         calendar: Calendar = .current) -> [WorldCommand] {
        [
            .setProgress(minutes: max(0, minutes), glowFromMinutes: nil),
            WorldClock.season(now: now, locale: locale, calendar: calendar),
            WorldClock.time(now: now, calendar: calendar),
        ]
    }
}

struct WorldHomeScreen<Toggle: View, ActivityChip: View, StartControl: View>: View {
    @State private var controller: WorldHostController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// "Show 3D" over a World Low Power Mode or Reduce Motion paused: on for this screen only.
    @State private var forceLive3D = false

    let model: WorldHomeModel
    var actions: WorldHudActions
    /// TASK-458: unlocked postcards with no picture yet. Once the World is up, it frames each
    /// one in turn and the picture is kept (as Android's, one try per World).
    var postcardTargets: [String] = []
    var hasNewPostcard = false
    @State private var attemptedPostcards: Set<String> = []
    var liveInvite: WatcherInboxInvite?
    var onWatchLiveInvite: (WatcherInboxInvite) -> Void
    @ViewBuilder let toggle: () -> Toggle
    @ViewBuilder let activityChip: () -> ActivityChip
    @ViewBuilder let startControl: () -> StartControl

    init(controller: @autoclosure @escaping () -> WorldHostController,
         model: WorldHomeModel,
         actions: WorldHudActions,
         postcardTargets: [String] = [],
         hasNewPostcard: Bool = false,
         liveInvite: WatcherInboxInvite? = nil,
         onWatchLiveInvite: @escaping (WatcherInboxInvite) -> Void = { _ in },
         @ViewBuilder toggle: @escaping () -> Toggle,
         @ViewBuilder activityChip: @escaping () -> ActivityChip,
         @ViewBuilder startControl: @escaping () -> StartControl) {
        _controller = State(wrappedValue: controller())
        self.model = model
        self.actions = actions
        self.postcardTargets = postcardTargets
        self.hasNewPostcard = hasNewPostcard
        self.liveInvite = liveInvite
        self.onWatchLiveInvite = onWatchLiveInvite
        self.toggle = toggle
        self.activityChip = activityChip
        self.startControl = startControl
    }

    var body: some View {
        ZStack {
            // Reduce Motion and Low Power Mode show the 2.5D frame and never start the 3D world.
            // The still World is the rider's own: the frame kept at the last pause, else the
            // picture of the checkpoint they last reached (Product 28 Dec, as Android #118).
            if hostFallback != nil {
                if let frame = controller.cachedFrame {
                    Image(uiImage: frame)
                        .resizable()
                        .scaledToFill()
                        .ignoresSafeArea()
                        .accessibilityHidden(true)
                } else {
                    WorldFallbackImage(placeId: stillPlaceId)
                }
            } else {
                WorldHostView(controller: controller) { WorldFallbackImage(placeId: stillPlaceId) }
                    .ignoresSafeArea()
            }
            WorldHudView(
                content: model.content,
                lastTrip: model.lastTrip,
                weekLines: model.weekLines,
                topCard: model.topCard,
                actions: actions,
                hasNewPostcard: hasNewPostcard,
                liveInvite: liveInvite,
                onWatchLiveInvite: onWatchLiveInvite,
                pausedNotice: pausedNotice,
                onShow3D: { forceLive3D = true },
                toggle: toggle,
                activityChip: activityChip,
                startControl: startControl
            )
        }
        .onAppear {
            controller.onTelemetry = { TelemetryManager.shared.trackHomeView($0) }
            WorldHomeSync.commands(minutes: model.minutes, now: Date()).forEach(controller.send)
        }
        .onChange(of: shownFallback, initial: true) { _, reason in
            if let reason { TelemetryManager.shared.trackHomeView(WorldFallbackPolicy.shownEvent(reason)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from the background: the season or the hour may have moved on.
            if phase == .active {
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                WorldHomeSync.commands(minutes: model.minutes, now: Date()).dropFirst().forEach(controller.send)
            }
        }
        .onChange(of: model.minutes) { _, minutes in
            controller.send(.setProgress(minutes: max(0, minutes), glowFromMinutes: nil))
        }
        .task(id: PostcardSnapshotKey(ready: worldReady && scenePhase == .active, targets: postcardTargets)) {
            await takePostcardPictures()
        }
    }

    private var worldReady: Bool {
        if case .ready = controller.state.phase { return hostFallback == nil }
        return false
    }

    /// Frames each missing postcard in the live World, one at a time, after the World settles.
    private func takePostcardPictures() async {
        guard worldReady, scenePhase == .active else { return }
        let targets = postcardTargets.filter { !attemptedPostcards.contains($0) }
        guard !targets.isEmpty else { return }
        try? await Task.sleep(nanoseconds: 600_000_000)
        let store = PostcardStore()
        for id in targets {
            guard !Task.isCancelled, worldReady else { return }
            attemptedPostcards.insert(id)
            if let url = await controller.snapshot(width: Postcards.snapshotWidth, height: Postcards.snapshotHeight,
                                                   checkpoint: id, within: 4) {
                _ = store.savePicture(dataURL: url, for: id)
            }
        }
    }

    private var hostFallback: String? {
        WorldFallbackPolicy.hostReason(reduceMotion: reduceMotion, lowPower: lowPower, forceLive3D: forceLive3D)
    }

    private var stillPlaceId: String? { WorldStill.placeId(minutes: model.minutes) }

    private var pausedNotice: WorldPausedNotice? {
        WorldFallbackPolicy.pausedLineKey(host: hostFallback).map {
            WorldPausedNotice(line: LocalizationHelper.localized($0), action: LocalizationHelper.localized("worldShow3d"))
        }
    }

    /// `world_fallback_shown` goes out each time the World appears on the frame, and again if
    /// the reason changes, as Android's.
    private var shownFallback: String? {
        WorldFallbackPolicy.shownReason(host: hostFallback, phase: controller.state.phase)
    }

}

private struct PostcardSnapshotKey: Equatable {
    let ready: Bool
    let targets: [String]
}

/// The plain sky behind everything until TASK-459's 2.5D art lands: the World page's own
/// background colour, so the crossfade into the 3D world doesn't flash.
struct WorldSkyFallback: View {
    var body: some View {
        LinearGradient(
            colors: [Color(red: 156 / 255, green: 195 / 255, blue: 224 / 255),
                     Color(red: 214 / 255, green: 232 / 255, blue: 242 / 255)],
            startPoint: .top, endPoint: .bottom
        )
        .accessibilityHidden(true)
    }
}
