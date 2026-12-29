import SwiftUI
import XCTest
@testable import track_me_ios

/// "Until ride stops" is the default share duration (shvm, 29 Dec 18:04;
/// `qa/1.9.8/until-ride-stops/SPEC.md`). Mirrors Android `UntilRideStopsTest`.
/// Set `TEST_RUNNER_TRACKME_RENDER_DIR` to write EN & DE large-text renders.
@MainActor
final class UntilRideStopsTests: XCTestCase {

    func testOptionsDefaultsAndPredicates() {
        XCTAssertEqual(LiveShareDurations.liveRideOptions, [240, 30, 60, 120])
        XCTAssertEqual(LiveShareDurations.liveRideDefaultMinutes, 240)
        XCTAssertEqual(LiveShareDurations.plainShareOptions(stopsWithRide: true), [1440, 30, 60, 120])
        XCTAssertEqual(LiveShareDurations.plainShareDefaultMinutes(stopsWithRide: true), 1440)
        XCTAssertEqual(LiveShareDurations.plainShareOptions(stopsWithRide: false), [30, 60, 120, 1440])
        XCTAssertEqual(LiveShareDurations.plainShareDefaultMinutes(stopsWithRide: false), 30)
        XCTAssertTrue(LiveShareDurations.isLiveRideUntilRideStops(240))
        XCTAssertFalse(LiveShareDurations.isLiveRideUntilRideStops(120))
        XCTAssertTrue(LiveShareDurations.isPlainShareUntilRideStops(1440, stopsWithRide: true))
        XCTAssertFalse(LiveShareDurations.isPlainShareUntilRideStops(1440, stopsWithRide: false))
    }

    func testAllSevenLanguagesMatchSpecVerbatim() {
        let expected: [(code: String, option: String, liveNote: String, plainNote: String)] = [
            ("en", "Until ride stops",
             "Sharing stops when your ride ends, or after 4 hours.",
             "Sharing stops when your ride ends, or after 24 hours."),
            ("es", "Hasta que termine la ruta",
             "Dejas de compartir al terminar la ruta o después de 4 horas.",
             "Dejas de compartir al terminar la ruta o después de 24 horas."),
            ("fr", "Jusqu'à la fin du trajet",
             "Le partage s'arrête à la fin du trajet, ou après 4 heures.",
             "Le partage s'arrête à la fin du trajet, ou après 24 heures."),
            ("de", "Bis zum Fahrtende",
             "Die Freigabe endet mit deiner Fahrt oder nach 4 Stunden.",
             "Die Freigabe endet mit deiner Fahrt oder nach 24 Stunden."),
            ("hi", "राइड खत्म होने तक",
             "राइड खत्म होने पर या 4 घंटे बाद शेयरिंग बंद हो जाती है।",
             "राइड खत्म होने पर या 24 घंटे बाद शेयरिंग बंद हो जाती है।"),
            ("ja", "ライド終了まで",
             "ライドが終わるか、4時間たつと共有が止まります。",
             "ライドが終わるか、24時間たつと共有が止まります。"),
            ("zh-Hans", "直到骑行结束",
             "骑行结束或满 4 小时后停止共享。",
             "骑行结束或满 24 小时后停止共享。"),
        ]
        for row in expected {
            XCTAssertEqual(LiveRideStrings.text("liveShareUntilRideStops", localeCode: row.code), row.option, row.code)
            XCTAssertEqual(LiveRideStrings.text("liveRideUntilRideStopsNote", localeCode: row.code), row.liveNote, row.code)
            XCTAssertEqual(LiveRideStrings.text("liveShareUntilRideStopsNote", localeCode: row.code), row.plainNote, row.code)
        }
    }

    func testLiveRidePresentationDefaultsToUntilRideStopsAndSwitchesNotes() {
        let defaultPres = LiveRideSharePresentation(
            state: LiveRideState(),
            activity: .cycle,
            isAuthenticated: true,
            isRecordingActive: false,
            offersRideWithoutLive: true,
            shareLiveEnabled: true,
            localeCode: "en"
        )
        XCTAssertEqual(defaultPres.durationChips.map(\.minutes), [240, 30, 60, 120])
        XCTAssertEqual(defaultPres.durationChips.map(\.label), ["Until ride stops", "30 min", "1 hr", "2 hr"])
        XCTAssertFalse(defaultPres.durationChips.map(\.label).contains("4 hr"))
        XCTAssertEqual(defaultPres.note(forDurationMinutes: 240), "Sharing stops when your ride ends, or after 4 hours.")
        XCTAssertEqual(defaultPres.note(forDurationMinutes: 60), "Live ride links stay active for up to 4 hours.")
    }

    func testPlainShareFlowTiedVsUnlinked() {
        var tied = LiveShareSetupFlowState(stopsWithRide: true)
        XCTAssertEqual(tied.selectedDurationMinutes, 1440)
        XCTAssertEqual(tied.timeLimitSummaryText(localeCode: "en"), "Share duration · Until ride stops")
        XCTAssertEqual(tied.timeLimitSummaryText(localeCode: "de"), "Freigabedauer · Bis zum Fahrtende")
        XCTAssertEqual(LiveShareSetupSheet.durationOptions(stopsWithRide: true), [1440, 30, 60, 120])
        XCTAssertEqual(LiveShareSetupSheet.formatDurationOption(1440, stopsWithRide: true, localeCode: "en"), "Until ride stops")
        tied.selectDuration(minutes: 60)
        XCTAssertEqual(tied.timeLimitSummaryText(localeCode: "en"), "Sharing time limit · 1 hr")

        var unlinked = LiveShareSetupFlowState(stopsWithRide: false)
        XCTAssertEqual(unlinked.selectedDurationMinutes, 30)
        XCTAssertEqual(unlinked.timeLimitSummaryText(localeCode: "en"), "Sharing time limit · 30 min")
        XCTAssertEqual(LiveShareSetupSheet.durationOptions(stopsWithRide: false), [30, 60, 120, 1440])
        XCTAssertEqual(LiveShareSetupSheet.formatDurationOption(1440, stopsWithRide: false, localeCode: "en"), "24 hr")
        _ = unlinked.handleHomeTap(liveSharingActive: false, groupActive: false, isAuthenticated: true, stopsWithRide: false)
        XCTAssertEqual(unlinked.selectedDurationMinutes, 30)
    }

    func testRenderSheetsInEnglishAndGermanLargeText() throws {
        guard let dir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"], !dir.isEmpty else {
            return
        }
        let outDir = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        func save<V: View>(_ view: V, name: String, width: CGFloat = 390, size: DynamicTypeSize = .large) throws {
            let hosted = view
                .frame(width: width)
                .background(Color(uiColor: .systemBackground))
                .environment(\.colorScheme, .light)
                .environment(\.dynamicTypeSize, size)
            let renderer = ImageRenderer(content: hosted)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.uiImage, "Failed to render \(name)")
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: outDir.appendingPathComponent(name))
        }

        let liveEn = LiveRideShareSheetContent(
            state: LiveRideSharePresentation(
                state: LiveRideState(), activity: .cycle, isAuthenticated: true,
                isRecordingActive: false, offersRideWithoutLive: true, shareLiveEnabled: true,
                localeCode: "en"
            ),
            trustedWatchers: [],
            durationMinutes: .constant(LiveShareDurations.liveRideDefaultMinutes),
            shareLiveEnabled: .constant(true),
            onStart: { _ in }, onStopOrLeave: {}, onShareLink: {}, onCopyLink: {}, onInviteWatcher: {},
            onToggleWatcherAutoNotify: { _, _ in }, onRequestRemove: { _ in }
        )
        try save(liveEn, name: "ios-live-ride-sheet-en.png", size: .large)

        let liveDe = LiveRideShareSheetContent(
            state: LiveRideSharePresentation(
                state: LiveRideState(), activity: .cycle, isAuthenticated: true,
                isRecordingActive: false, offersRideWithoutLive: true, shareLiveEnabled: true,
                localeCode: "de"
            ),
            trustedWatchers: [],
            durationMinutes: .constant(LiveShareDurations.liveRideDefaultMinutes),
            shareLiveEnabled: .constant(true),
            onStart: { _ in }, onStopOrLeave: {}, onShareLink: {}, onCopyLink: {}, onInviteWatcher: {},
            onToggleWatcherAutoNotify: { _, _ in }, onRequestRemove: { _ in }
        )
        try save(liveDe, name: "ios-live-ride-sheet-de-ax1.png", size: .accessibility1)

        let manager = LiveSharingManager()
        let plainEn = LiveShareSetupSheet(
            liveSharingManager: manager,
            trustedWatchers: [],
            isAuthenticated: true,
            groupActive: false,
            onDismiss: {},
            onStartDirectShare: { _ in },
            onStopShare: {},
            onShareLink: {},
            onCopyLink: {},
            onInviteWatcher: {},
            onToggleWatcherAutoNotify: { _, _ in },
            onRemoveWatcher: { _ in },
            stopsWithRide: true,
            isEditingDuration: true,
            localeCode: "en"
        )
        let plainDe = LiveShareSetupSheet(
            liveSharingManager: manager,
            trustedWatchers: [],
            isAuthenticated: true,
            groupActive: false,
            onDismiss: {},
            onStartDirectShare: { _ in },
            onStopShare: {},
            onShareLink: {},
            onCopyLink: {},
            onInviteWatcher: {},
            onToggleWatcherAutoNotify: { _, _ in },
            onRemoveWatcher: { _ in },
            stopsWithRide: true,
            isEditingDuration: true,
            localeCode: "de"
        )
        // Render via UIHostingController since LiveShareSetupSheet wraps NavigationStack.
        for (name, view, size) in [
            ("ios-plain-share-sheet-en.png", plainEn, DynamicTypeSize.large),
            ("ios-plain-share-sheet-de-ax1.png", plainDe, DynamicTypeSize.accessibility1),
        ] {
            let host = UIHostingController(rootView: view.environment(\.colorScheme, .light).environment(\.dynamicTypeSize, size))
            host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 780)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { ctx in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let data = try XCTUnwrap(image.pngData())
            try data.write(to: outDir.appendingPathComponent(name))
        }
    }
}
