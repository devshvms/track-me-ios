import Foundation
import Photos
import UIKit

// TASK-465 (SCOPE_1.9.8 §13 Save and share): the MP4 is made only on Save or Share, from the same
// composer the preview plays, so the file matches what the rider saw.
enum RecapVideoExport {
    /// 720 × 1280 at 30 fps, the keyframes' own size; the bitrate is the ride replay's.
    nonisolated static let spec = VideoEncoderSpec(width: 720, height: 1280, fps: 30, bitRate: 8_000_000)

    /// Every frame up to the end card's last; the encoder times each one as frame / fps, so the
    /// file is exactly this long whatever the phone's drawing speed.
    nonisolated static func frameCount(durationSeconds: Double, fps: Int) -> Int {
        guard durationSeconds.isFinite, durationSeconds > 0, fps > 0 else { return 0 }
        return Int((durationSeconds * Double(fps)).rounded(.up))
    }

    nonisolated static func directory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("recap-export", isDirectory: true)
    }

    /// Writes the recap. Cancelling the task (Cancel, or leaving the app) throws
    /// `CancellationError` and leaves no partial file (`VideoFrameEncoder`).
    static func export(composer: RecapFrameComposer, durationSeconds: Double, directory: URL = directory(),
                       spec: VideoEncoderSpec = spec, onProgress: @escaping (Float) -> Void) async throws -> URL {
        let frames = frameCount(durationSeconds: durationSeconds, fps: spec.fps)
        guard frames > 0 else { throw VideoFrameEncoderError.writerFailed("Empty recap") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("TrackMe_Recap_\(UUID().uuidString).mp4")
        let width = CGFloat(spec.width), height = CGFloat(spec.height), fps = Double(spec.fps)
        try await VideoFrameEncoder.encode(to: output, spec: spec, frameCount: frames, onProgress: onProgress) { context, frame in
            composer.draw(context: context, width: width, height: height, t: Double(frame) / fps)
        }
        return output
    }

    /// Photos, with the existing add-only permission (§13: no new permission).
    static func saveToPhotos(_ url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
        }
    }

    /// The text that goes with the video: Android's link, with the period's campaign.
    nonisolated static func shareLink(_ period: RecapPeriod) -> String {
        "https://trackme.shvms.in/?utm_campaign=\(period.utmCampaign)"
    }

    /// `recap_shared`'s target from the share sheet's choice, in Android's coarse buckets.
    nonisolated static func shareTarget(_ activity: String?) -> RecapTelemetry.ShareTarget {
        guard let activity = activity?.lowercased() else { return .other }
        if activity == "com.apple.uikit.activity.savetocameraroll" { return .saved }
        if activity.contains("instagram") { return .instagram }
        if activity.contains("whatsapp") { return .whatsapp }
        return .other
    }
}
