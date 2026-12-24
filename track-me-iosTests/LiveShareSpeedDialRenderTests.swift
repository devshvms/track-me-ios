import SwiftUI
import XCTest
@testable import track_me_ios

/// TASK-428: pictures of the open speed-dial for the visual sign-off, ahead of the device pass:
/// light and dark, 0 and 3 viewers, default and largest text. To keep the PNGs, run with
/// `TEST_RUNNER_TRACKME_RENDER_DIR=<folder>`; otherwise they are only rendered and checked.
@MainActor
final class LiveShareSpeedDialRenderTests: XCTestCase {

    func testTheOpenSpeedDialRendersInEveryStateTheSpecLists() throws {
        let outDir = ProcessInfo.processInfo.environment["TRACKME_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }
        for scheme in [ColorScheme.light, .dark] {
            for viewers in [0, 3] {
                for size in [DynamicTypeSize.large, .accessibility5] {
                    let renderer = ImageRenderer(content: scene(scheme: scheme, viewers: viewers, size: size))
                    renderer.scale = 3
                    let image = try XCTUnwrap(renderer.uiImage, "the speed-dial renders")
                    XCTAssertGreaterThan(image.size.width, 0)
                    if let outDir, let png = image.pngData() {
                        let name = "ios_speed-dial_\(scheme == .dark ? "dark" : "light")_\(viewers)-viewers_font-\(size == .large ? "default" : "largest").png"
                        try png.write(to: outDir.appendingPathComponent(name))
                    }
                }
            }
        }
    }

    /// The stack above the open button, laid out the way the drawer lays it out: as an overlay on
    /// the 48 pt button, raised 12 pt above it. That path matters: the overlay only offers the
    /// button's own width, so this is where captions would truncate. The button copies how the
    /// drawer draws itself while open: `xmark` in `.primary` on `systemGray4`.
    private func scene(scheme: ColorScheme, viewers: Int, size: DynamicTypeSize) -> some View {
        ZStack(alignment: .bottomTrailing) {
            (scheme == .dark ? Color(hex: 0x1B2330) : Color(hex: 0xE4E8EC))
            Image(systemName: "xmark")
                .font(.title2)
                .dynamicTypeSize(...LiveShareActionDrawer.largestIconTypeSize)
                .foregroundStyle(.primary)
                .frame(width: LiveShareActionDrawer.v2Size, height: LiveShareActionDrawer.v2Size)
                .background(Color(.systemGray4), in: Circle())
                .overlay(alignment: .bottomTrailing) {
                    LiveShareSpeedDialStack(activeViewers: viewers, onAction: { _ in }, onClose: {})
                        .offset(y: -(LiveShareActionDrawer.v2Size + 12))
                }
                .padding(24)
        }
        .frame(width: 402, height: size == .large ? 420 : 640)
        .environment(\.colorScheme, scheme)
        .environment(\.dynamicTypeSize, size)
    }
}
