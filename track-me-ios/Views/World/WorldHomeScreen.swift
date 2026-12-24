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

extension WorldHomeModel {
    /// Built from what Classic Home already shows: the Moving level's minutes (the world's levels
    /// are today's thresholds) and this week's trips against the catalog's default goal.
    /// The Last trip postcard waits for its TASK-460 string; until then it doesn't show.
    static func make(gamificationMillis: Int64, weekTrips: Int, catalog: WorldCatalog,
                     localeCode: String? = nil) -> WorldHomeModel {
        let minutes = Int(max(0, gamificationMillis) / 60_000)
        let content = WorldHudContent(progress: catalog.progress(atMinutes: Double(minutes)), catalog: catalog,
                                      weekDone: weekTrips, weekGoal: catalog.weeklyGoal.default,
                                      localeCode: localeCode)
        return WorldHomeModel(content: content, minutes: minutes, lastTrip: nil, weekLines: [], topCard: nil)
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

    let model: WorldHomeModel
    var actions: WorldHudActions
    @ViewBuilder let toggle: () -> Toggle
    @ViewBuilder let activityChip: () -> ActivityChip
    @ViewBuilder let startControl: () -> StartControl

    init(controller: @autoclosure @escaping () -> WorldHostController,
         model: WorldHomeModel,
         actions: WorldHudActions,
         @ViewBuilder toggle: @escaping () -> Toggle,
         @ViewBuilder activityChip: @escaping () -> ActivityChip,
         @ViewBuilder startControl: @escaping () -> StartControl) {
        _controller = State(wrappedValue: controller())
        self.model = model
        self.actions = actions
        self.toggle = toggle
        self.activityChip = activityChip
        self.startControl = startControl
    }

    var body: some View {
        ZStack {
            WorldHostView(controller: controller) { WorldSkyFallback() }
                .ignoresSafeArea()
            WorldHudView(
                content: model.content,
                lastTrip: model.lastTrip,
                weekLines: model.weekLines,
                topCard: model.topCard,
                actions: actions,
                toggle: toggle,
                activityChip: activityChip,
                startControl: startControl
            )
        }
        .onAppear {
            WorldHomeSync.commands(minutes: model.minutes, now: Date()).forEach(controller.send)
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from the background: the season or the hour may have moved on.
            if phase == .active {
                WorldHomeSync.commands(minutes: model.minutes, now: Date()).dropFirst().forEach(controller.send)
            }
        }
        .onChange(of: model.minutes) { _, minutes in
            controller.send(.setProgress(minutes: max(0, minutes), glowFromMinutes: nil))
        }
    }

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
