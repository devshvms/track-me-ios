import AVFoundation
import CoreGraphics
import CoreLocation
import UIKit
import MapKit

enum ReplayVideoExporterError: Error {
    case invalidRoute
    case writerFailed(String)
    case cancelled
}

enum ReplayVideoExporter {
    static func export(
        points: [GPSPoint],
        stats: ReplayStats,
        config: ReplayExportConfig,
        outputDirectory: URL,
        mapSnapshot: UIImage?,
        routeProjection: [(CGFloat, CGFloat)]?,
        onProgress: @escaping (Float) -> Void
    ) async throws -> URL {
        guard points.count >= 2 else { throw ReplayVideoExporterError.invalidRoute }
        return try await Task.detached(priority: .userInitiated) {
            try await encode(points: points, stats: stats, config: config, outputDirectory: outputDirectory,
                             mapSnapshot: mapSnapshot, routeProjection: routeProjection, onProgress: onProgress)
        }.value
    }

    /// Captures only the supplied route and returns MapKit's authoritative
    /// pixel projection alongside the bitmap. Callers should pass privacy-
    /// trimmed points, never the live user-facing map.
    static func captureRouteSnapshot(points: [GPSPoint], size: CGSize) async -> (UIImage?, [(CGFloat, CGFloat)]?) {
        guard !points.isEmpty else { return (nil, nil) }
        let coordinates = points.map(\.coordinate)
        var minLat = coordinates[0].latitude, maxLat = minLat
        var minLon = coordinates[0].longitude, maxLon = minLon
        for coordinate in coordinates {
            minLat = min(minLat, coordinate.latitude); maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude); maxLon = max(maxLon, coordinate.longitude)
        }
        let options = MKMapSnapshotter.Options()
        options.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.0001, (maxLat - minLat) * 1.5), longitudeDelta: max(0.0001, (maxLon - minLon) * 1.5)))
        options.size = size
        options.scale = await MainActor.run {
            (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen.scale ?? 2
        }
        return await withCheckedContinuation { continuation in
            MKMapSnapshotter(options: options).start { snapshot, error in
                guard let snapshot, error == nil else { continuation.resume(returning: (nil, nil)); return }
                let projection = coordinates.map { point in
                    let pixel = snapshot.point(for: point)
                    return (pixel.x / options.size.width, pixel.y / options.size.height)
                }
                continuation.resume(returning: (snapshot.image, projection))
            }
        }
    }

    private static func encode(
        points: [GPSPoint], stats: ReplayStats, config: ReplayExportConfig, outputDirectory: URL,
        mapSnapshot: UIImage?, routeProjection: [(CGFloat, CGFloat)]?, onProgress: @escaping (Float) -> Void
    ) async throws -> URL {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let output = outputDirectory.appendingPathComponent("TrackMe_Replay_\(UUID().uuidString).mp4")
        let frameCount = config.targetDurationSeconds * config.fps
        let spec = VideoEncoderSpec(width: config.width, height: config.height, fps: config.fps, bitRate: 8_000_000)
        do {
            try await VideoFrameEncoder.encode(to: output, spec: spec, frameCount: frameCount, onProgress: onProgress) { context, frame in
                let progress = ReplayStatsInterpolation.progressForFrame(points: points, frame: frame, frameCount: frameCount)
                let frameStats = ReplayStatsInterpolation.replayStatsAtProgress(points: points, progress: progress, fallback: stats)
                ReplayFrameRenderer.render(context: context, points: points, progress: Double(progress), persona: config.persona,
                                           stats: frameStats, config: config, mapSnapshot: mapSnapshot, routeProjection: routeProjection)
            }
            return output
        } catch is CancellationError {
            throw ReplayVideoExporterError.cancelled
        } catch VideoFrameEncoderError.writerFailed(let message) {
            throw ReplayVideoExporterError.writerFailed(message)
        } catch {
            if error is ReplayVideoExporterError { throw error }
            throw ReplayVideoExporterError.writerFailed(error.localizedDescription)
        }
    }
}
