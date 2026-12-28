import SwiftUI
import WebKit

// TASK-456 (1.9.8 spike, draft only): the World layer of Gamified Home. First paint is the frame
// cached at the last pause, or the 2.5D fallback the caller passes (TASK-459 art); the 3D world
// fades in over it once `ready` arrives, and the fallback stays if the host falls back.
// `WorldHudView` sits on top.

struct WorldHostView<Fallback: View>: View {
    let controller: WorldHostController
    @ViewBuilder let fallback: () -> Fallback

    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = false

    var body: some View {
        ZStack {
            // First paint: the frame cached at the last pause, also under a fallback (as Android
            // #118: the rider's own World, not the city), else the 2.5D world.
            if let frame = controller.cachedFrame {
                Image(uiImage: frame)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            } else {
                fallback()
            }
            if !controller.state.isShowingFallback {
                // Loads underneath and crossfades in only once `ready` says `init` arrived.
                WorldWebView(controller: controller)
                    // A rebuilt web view (World after sleep, build 142) replaces the old one.
                    .id(controller.generation)
                    .ignoresSafeArea()
                    .opacity(controller.showsLiveWorld ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: controller.showsLiveWorld)
            }
        }
        .onAppear { onScreen = true; updateVisibility() }
        .onDisappear { onScreen = false; updateVisibility() }
        .onChange(of: scenePhase) { updateVisibility() }
    }

    private func updateVisibility() {
        controller.setVisible(sceneActive: scenePhase == .active, onScreen: onScreen)
    }
}

private struct WorldWebView: UIViewRepresentable {
    let controller: WorldHostController

    func makeUIView(context: Context) -> WKWebView {
        controller.makeWebView()
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: ()) {
        uiView.stopLoading()
    }
}
