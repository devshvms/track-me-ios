import SwiftUI
import WebKit

// TASK-456 (1.9.8 spike, draft only): the World layer of the hub. Shows the 3D world, or the
// 2.5D fallback the caller passes (TASK-459 art) once the host falls back. The native HUD sits
// on top of this view in a later slice.

struct WorldHostView<Fallback: View>: View {
    let controller: WorldHostController
    @ViewBuilder let fallback: () -> Fallback

    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = false

    var body: some View {
        Group {
            if controller.state.isShowingFallback {
                fallback()
            } else {
                WorldWebView(controller: controller)
                    .ignoresSafeArea()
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
