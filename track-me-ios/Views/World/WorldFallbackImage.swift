import SwiftUI
import UIKit

// TASK-456 + TASK-459: the 2.5D World under the HUD, the bundled frame for the phone's country,
// season and day or night. Decoded off the main thread; the sky gradient shows meanwhile and
// stays if a frame is missing, so Home never shows a blank.
struct WorldFallbackImage: View {
    @State private var image: UIImage?

    var body: some View {
        // Day and night change at sunrise and sunset; a check every few minutes is plenty.
        TimelineView(.periodic(from: .now, by: 300)) { context in
            let url = WorldFallbackFrame.url(now: context.date, region: Locale.current.region?.identifier)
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
