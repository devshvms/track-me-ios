import AVFoundation
import XCTest
@testable import track_me_ios

final class VideoFrameEncoderTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("encoder-test-\(UUID().uuidString).mp4")
    }

    func testPresentationTimeIsFrameOverFps() {
        XCTAssertEqual(VideoFrameEncoder.presentationTime(frame: 0, fps: 30).seconds, 0, accuracy: 1e-9)
        // The last frame of a 50 s recap, as on Android (49_966_666 µs).
        XCTAssertEqual(VideoFrameEncoder.presentationTime(frame: 1_499, fps: 30).seconds, 49.966_666, accuracy: 1e-6)
    }

    func testFileLengthFollowsTheFrameCountNotTheDrawSpeed() async throws {
        let url = tempURL()
        defer { try? FileManager.default.removeItem(at: url) }
        var drawn: [Int] = []
        try await VideoFrameEncoder.encode(to: url, spec: VideoEncoderSpec(width: 64, height: 64, fps: 30, bitRate: 500_000), frameCount: 45) { context, frame in
            drawn.append(frame)
            context.setFillColor(CGColor(red: CGFloat(frame) / 45, green: 0.4, blue: 0.6, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        XCTAssertEqual(drawn, Array(0..<45))
        let duration = try await AVURLAsset(url: url).load(.duration)
        XCTAssertEqual(duration.seconds, 1.5, accuracy: 0.05)
    }

    func testAFailedDrawLeavesNoPartialFile() async {
        struct Boom: Error {}
        let url = tempURL()
        do {
            try await VideoFrameEncoder.encode(to: url, spec: VideoEncoderSpec(width: 64, height: 64, fps: 30, bitRate: 500_000), frameCount: 30) { _, frame in
                if frame == 5 { throw Boom() }
            }
            XCTFail("expected the draw error")
        } catch {
            XCTAssertTrue(error is Boom)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
