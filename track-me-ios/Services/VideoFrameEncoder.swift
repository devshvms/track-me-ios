import AVFoundation
import CoreGraphics

enum VideoFrameEncoderError: Error, Equatable {
    case writerFailed(String)
}

struct VideoEncoderSpec: Equatable {
    let width: Int
    let height: Int
    let fps: Int
    let bitRate: Int
}

/// The H.264 writer shared by the ride replay and the recap video (TASK-464). Each frame gets an
/// explicit presentation time of `frame / fps`, so the file's length depends only on the frame
/// count, never on how fast the frames were drawn.
enum VideoFrameEncoder {
    static func presentationTime(frame: Int, fps: Int) -> CMTime {
        CMTime(value: Int64(frame), timescale: Int32(fps))
    }

    /// Writes `frameCount` frames to `output`. On failure or cancellation the partial file is
    /// removed and the error is rethrown (`CancellationError` stays a `CancellationError`).
    static func encode(
        to output: URL,
        spec: VideoEncoderSpec,
        frameCount: Int,
        onProgress: @escaping (Float) -> Void = { _ in },
        drawFrame: (CGContext, Int) throws -> Void
    ) async throws {
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: spec.width,
            AVVideoHeightKey: spec.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: spec.bitRate]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: spec.width,
            kCVPixelBufferHeightKey as String: spec.height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(input) else { throw VideoFrameEncoderError.writerFailed("Unable to add video input") }
        writer.add(input)
        guard writer.startWriting() else { throw VideoFrameEncoderError.writerFailed(writer.error?.localizedDescription ?? "Unable to start writer") }
        writer.startSession(atSourceTime: .zero)

        var lastPublished: Float = -1
        do {
            for frame in 0..<frameCount {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 5_000_000)
                    try Task.checkCancellation()
                }
                guard let pool = adaptor.pixelBufferPool else { throw VideoFrameEncoderError.writerFailed("Missing pixel buffer pool") }
                var pixelBuffer: CVPixelBuffer?
                guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer else {
                    throw VideoFrameEncoderError.writerFailed("Unable to allocate frame buffer")
                }
                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
                guard let base = CVPixelBufferGetBaseAddress(pixelBuffer), let context = CGContext(
                    data: base, width: spec.width, height: spec.height,
                    bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
                    throw VideoFrameEncoderError.writerFailed("Unable to create frame context")
                }
                try drawFrame(context, frame)
                guard adaptor.append(pixelBuffer, withPresentationTime: presentationTime(frame: frame, fps: spec.fps)) else {
                    throw VideoFrameEncoderError.writerFailed(writer.error?.localizedDescription ?? "Unable to append frame")
                }
                let current = Float(frame + 1) / Float(frameCount)
                if current - lastPublished >= 0.02 || frame == frameCount - 1 {
                    lastPublished = current
                    await MainActor.run { onProgress(current) }
                }
                // Both encoders run on the main actor: give touches (Cancel) and the progress bar
                // a turn between frames, so an export never freezes the screen.
                await Task.yield()
            }
            input.markAsFinished()
            await withCheckedContinuation { continuation in writer.finishWriting { continuation.resume() } }
            guard writer.status == .completed else { throw VideoFrameEncoderError.writerFailed(writer.error?.localizedDescription ?? "Video encoding failed") }
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw error
        }
    }
}
