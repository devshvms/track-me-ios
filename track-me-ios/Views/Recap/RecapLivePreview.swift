import CoreLocation
import Observation
import SwiftUI

/// The recap preview's state (SCOPE_1.9.8 §13 Preview: it plays live in the app, with no file
/// made). It prepares the period's trips once, then rebuilds the composer for the ticked trips
/// and the place-name and country switches. The dark fallback frames show at once and the map
/// snapshots replace them when they arrive; they're kept per set of ticked trips, so flipping a
/// switch doesn't snapshot again.
@MainActor @Observable
final class RecapLivePreviewModel {
    private(set) var composer: RecapFrameComposer?
    private(set) var durationSeconds: Double = 0
    private(set) var isPreparing = false
    /// True once the map snapshots replaced the dark fallback frames.
    private(set) var hasMapFrames = false

    @ObservationIgnored private var prepared: [RecapPreparedTrip] = []
    @ObservationIgnored private var preparedKey: String?
    @ObservationIgnored private var keyframeCache: [String: RecapKeyframes] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let snapshot: RecapKeyframeBuilder.Snapshot?
    @ObservationIgnored private var playing: (RecapPreviewInputs, RecapKeyframes, RecapComposerOptions)?

    /// `snapshot` nil means MapKit's (`RecapKeyframeBuilder.mapSnapshot`); tests pass a stand-in.
    init(snapshot: RecapKeyframeBuilder.Snapshot? = nil) {
        self.snapshot = snapshot
    }

    /// Route processing and the city lookups, once per period.
    func prepare(_ selection: RecapSelection, points: (UUID) async -> [GPSPoint],
                 place: (CLLocationCoordinate2D) async -> RecapPlace, localeCode: String) async {
        let key = Self.periodKey(selection)
        guard preparedKey != key else { return }
        generation += 1
        composer = nil
        isPreparing = true
        prepared = await RecapPreparation.prepare(selection, points: points, place: place, localeCode: localeCode)
        preparedKey = key
        keyframeCache = [:]
        isPreparing = false
    }

    /// Rebuilds what plays. Nothing plays while the period isn't prepared or nothing is ticked.
    func update(_ selection: RecapSelection, included: Set<UUID>, options: RecapComposerOptions,
                unit: UnitSystem, localeCode: String) async {
        generation += 1
        let mine = generation
        guard preparedKey == Self.periodKey(selection),
              let inputs = RecapPreviewInputs.make(prepared: prepared, selection: selection, included: included,
                                                   unit: unit, localeCode: localeCode) else {
            composer = nil
            playing = nil
            durationSeconds = 0
            hasMapFrames = false
            return
        }
        let key = Self.keyframeKey(prepared: prepared, included: included)
        let cached = keyframeCache[key]
        install(inputs, cached ?? RecapKeyframeBuilder.fallback(routes: inputs.routes, plan: inputs.plan), options)
        hasMapFrames = cached != nil
        guard cached == nil else { return }
        let maps = await RecapKeyframeBuilder.build(routes: inputs.routes, plan: inputs.plan, snapshot: snapshot)
        keyframeCache[key] = maps
        guard mine == generation else { return }
        install(inputs, maps, options)
        hasMapFrames = true
    }

    private func install(_ inputs: RecapPreviewInputs, _ keyframes: RecapKeyframes, _ options: RecapComposerOptions) {
        composer = RecapFrameComposer(plan: inputs.plan, trips: inputs.trips, keyframes: keyframes, text: inputs.text,
                                      options: options)
        playing = (inputs, keyframes, options)
        durationSeconds = inputs.plan.durationSeconds
    }

    /// A composer of its own for the export, with exactly what plays now: the preview keeps
    /// drawing its own while the file is made, and they don't share decoded frames.
    func exportComposer() -> RecapFrameComposer? {
        guard let (inputs, keyframes, options) = playing else { return nil }
        return RecapFrameComposer(plan: inputs.plan, trips: inputs.trips, keyframes: keyframes, text: inputs.text,
                                  options: options)
    }

    nonisolated static func periodKey(_ selection: RecapSelection) -> String {
        "\(selection.window.period)|\(selection.window.key)"
    }

    /// The ticked trips in prepared order: the map frames depend on nothing else.
    static func keyframeKey(prepared: [RecapPreparedTrip], included: Set<UUID>) -> String {
        prepared.map(\.candidate.id).filter(included.contains).map(\.uuidString).joined(separator: ",")
    }

    /// Where the preview is after `elapsed` seconds of playing: it loops.
    nonisolated static func playhead(elapsed: Double, duration: Double) -> Double {
        guard duration > 0, elapsed.isFinite else { return 0 }
        let t = elapsed.truncatingRemainder(dividingBy: duration)
        return t < 0 ? t + duration : t
    }
}

/// Plays the composer's frames in a 9:16 card, looping, with play and pause.
struct RecapLivePreview: View {
    let composer: RecapFrameComposer
    let durationSeconds: Double
    let accessibilitySummary: String

    @State private var playedBefore: Double = 0
    @State private var playingSince: Date? = Date()

    var body: some View {
        TimelineView(.animation(paused: playingSince == nil)) { timeline in
            Canvas(rendersAsynchronously: false) { context, size in
                let t = RecapLivePreviewModel.playhead(elapsed: elapsed(at: timeline.date), duration: durationSeconds)
                context.withCGContext { cg in
                    // The composer flips for the encoder's bottom-up bitmap; a Canvas is already
                    // top-down, so flip first and the two cancel out.
                    cg.translateBy(x: 0, y: size.height)
                    cg.scaleBy(x: 1, y: -1)
                    composer.draw(context: cg, width: size.width, height: size.height, t: t)
                }
            }
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(alignment: .bottomTrailing) {
            Button(action: togglePlaying) {
                Image(systemName: playingSince == nil ? "play.fill" : "pause.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .padding(12)
            .accessibilityLabel(playingSince == nil
                                ? (RecapStrings.text("recapPlayLabel") ?? "Play")
                                : (RecapStrings.text("recapPauseLabel") ?? "Pause"))
            .accessibilityIdentifier("recap_play_pause")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityIdentifier("recap_live_preview")
    }

    private func elapsed(at date: Date) -> Double {
        playedBefore + (playingSince.map { date.timeIntervalSince($0) } ?? 0)
    }

    private func togglePlaying() {
        if let since = playingSince {
            playedBefore += Date().timeIntervalSince(since)
            playingSince = nil
        } else {
            playingSince = Date()
        }
    }
}
