import SwiftUI
import UIKit

// TASK-456 + TASK-459: the 2.5D World under the HUD, the bundled frame for the phone's country,
// season and day or night. Decoded off the main thread; the sky gradient shows meanwhile and
// stays if a frame is missing, so Home never shows a blank.
struct WorldFallbackImage: View {
    /// The checkpoint the rider last reached, once past the start: its picture shows instead of the
    /// starting city's season frame (Product 28 Dec, as Android #118).
    var placeId: String? = nil
    @State private var image: UIImage?

    var body: some View {
        // Day and night change at sunrise and sunset; a check every few minutes is plenty.
        TimelineView(.periodic(from: .now, by: 300)) { context in
            let url = placeId.flatMap { PostcardStore.bundledPictureURL($0) }
                ?? WorldFallbackFrame.url(now: context.date, region: Locale.current.region?.identifier)
            ZStack {
                WorldSkyFallback()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .accessibilityHidden(true)
                }
            }
            .task(id: url) {
                guard let url else { image = nil; return }
                let decoded = await Task.detached(priority: .userInitiated) {
                    UIImage(contentsOfFile: url.path)?.preparingForDisplay()
                }.value
                if !Task.isCancelled { image = decoded }
            }
        }
        .ignoresSafeArea()
    }
}

/// Where the rider stands, for the still World: the checkpoint last reached once past the start;
/// nil at the start, where the city's season frame shows (as Android #118's `progress.done > 1`).
enum WorldStill {
    static let checkpoints: [WorldCatalog.Checkpoint] = (try? WorldCatalog.bundled())?.checkpoints ?? []

    static func placeId(minutes: Int, checkpoints: [WorldCatalog.Checkpoint] = checkpoints) -> String? {
        let reached = checkpoints.filter { $0.minutes <= Double(max(0, minutes)) }
        return reached.count > 1 ? reached.last?.id : nil
    }
}
