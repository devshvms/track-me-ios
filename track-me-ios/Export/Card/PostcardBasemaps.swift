import Foundation

/// A basemap belongs to one trimmed route at one card size.
nonisolated struct PostcardBasemapKey: Hashable {
    let route: ShareCardRoute
    let size: ShareCardSize

    init?(_ content: ShareCardContent) {
        guard content.composition == .postcard, let route = content.route else { return nil }
        self.route = route
        self.size = content.size
    }
}

extension ShareCardRoute: Hashable {
    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(runs.count)
        hasher.combine(runs.first?.first?.latitude)
        hasher.combine(runs.last?.last?.longitude)
        hasher.combine(endsTrimmed)
    }
}

/// Share Studio's postcard basemaps (SCOPE_1.9.6 §4 "iOS E2E findings" 3), one per route and size.
///
/// Every capture is owned by its own key, and its result is stored under that key, so a capture that
/// lands after the card moved on to another size or composition only fills the cache: it can neither
/// mark the visible card ready nor hold another card back. A capture that fails (offline) is stored
/// too, as `nil`: that card is ready, on its plain ground.
@MainActor
final class PostcardBasemaps {
    enum Lookup: Equatable {
        /// Not a postcard, or the route is off: there is no basemap to wait for.
        case notNeeded
        /// Captured; `nil` when the capture failed and the card keeps its plain ground.
        case ready(CardBackdrop?)
        /// Being captured. Render the plain ground for now; Save and Share wait.
        case loading

        var isExportReady: Bool { self != .loading }

        static func == (lhs: Lookup, rhs: Lookup) -> Bool {
            switch (lhs, rhs) {
            case (.notNeeded, .notNeeded), (.loading, .loading): true
            case let (.ready(a), .ready(b)): (a == nil) == (b == nil)
            default: false
            }
        }
    }

    private let capture: (ShareCardContent) async -> CardBackdrop?
    private var captured: [PostcardBasemapKey: CardBackdrop?] = [:]
    private var inFlight: [PostcardBasemapKey: Task<Void, Never>] = [:]
    /// Called on the main actor after any capture lands, so the studio can render again.
    var onCapture: () -> Void = {}

    init(capture: @escaping (ShareCardContent) async -> CardBackdrop? = { await ShareCardBackdrop.capture(content: $0) }) {
        self.capture = capture
    }

    /// The basemap for this content, starting its capture when there is none yet.
    func lookup(_ content: ShareCardContent) -> Lookup {
        guard let key = PostcardBasemapKey(content) else { return .notNeeded }
        if let backdrop = captured[key] { return .ready(backdrop) }
        if inFlight[key] == nil {
            inFlight[key] = Task { [weak self, capture] in
                let backdrop = await capture(content)
                guard let self, !Task.isCancelled else { return }
                self.captured[key] = .some(backdrop)
                self.inFlight[key] = nil
                self.onCapture()
            }
        }
        return .loading
    }
}
