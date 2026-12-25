import CoreLocation
import UIKit

/// Takes the recap's map keyframes for a plan (SCOPE_1.9.8 §13), as Android #87's
/// `RecapVideoPipeline` does: the wide opening shot and the end card frame every trip, each drawn
/// trip gets its own shot, and the overview after trip `i` frames trips 0 to `i + 1`. Each shot
/// carries only its own routes, projected by the snapshot itself.
///
/// A shot whose snapshot fails, or that has no points to frame, gets the offline fallback: a dark
/// fill with the routes fitted into the same box as Android's, so the preview always plays. The
/// end card reuses the wide shot, since both frame every trip.
@MainActor
enum RecapKeyframeBuilder {
    /// The snapshot's size, as the gate measured it.
    nonisolated static let pixels = CGSize(width: 720, height: 1280)

    /// Takes one shot: frames `framing`, returns the image and each route in its pixels.
    typealias Snapshot = @MainActor (_ framing: [CLLocationCoordinate2D], _ routes: [Int: [CLLocationCoordinate2D]],
                                     _ pixels: CGSize) async throws -> (image: UIImage, routes: [Int: [CGPoint]])

    /// Which trips each shot frames, by index into the prepared trips.
    struct Subsets: Equatable {
        let wide: [Int]
        let perTrip: [Int: [Int]]
        let overviews: [Int: [Int]]
    }

    nonisolated static func subsets(plan: RecapTimeline.Plan, count: Int) -> Subsets {
        let all = Array(0..<max(0, count))
        var perTrip: [Int: [Int]] = [:]
        for shot in plan.trips where shot.tripIndex < count { perTrip[shot.tripIndex] = [shot.tripIndex] }
        var overviews: [Int: [Int]] = [:]
        for overview in plan.overviews where count > 0 {
            overviews[overview.afterTripIndex] = Array(0...min(overview.afterTripIndex + 1, count - 1))
        }
        return Subsets(wide: all, perTrip: perTrip, overviews: overviews)
    }

    static let mapSnapshot: Snapshot = { framing, routes, pixels in
        let shot = try await RecapMapSnapshotter.snapshot(framing: framing, routes: routes, pixels: pixels)
        return (shot.image, shot.routes)
    }

    /// `routes[i]` is prepared trip `i`'s route (`RecapRoute.flattened.points`).
    static func build(routes: [[CLLocationCoordinate2D]], plan: RecapTimeline.Plan, pixels: CGSize = pixels,
                      snapshot: Snapshot? = nil) async -> RecapKeyframes {
        let snapshot = snapshot ?? mapSnapshot
        let sets = subsets(plan: plan, count: routes.count)
        func shot(_ indices: [Int]) async -> RecapKeyframe {
            let subset = Dictionary(uniqueKeysWithValues: indices.map { ($0, routes[$0]) })
            let framing = indices.flatMap { routes[$0] }
            guard !Task.isCancelled, !framing.isEmpty,
                  let taken = try? await snapshot(framing, subset, pixels) else {
                return fallback(routes: routes, indices: indices, pixels: pixels)
            }
            return RecapKeyframe.compressed(taken.image, routes: taken.routes)
        }
        let wide = await shot(sets.wide)
        var perTrip: [Int: RecapKeyframe] = [:]
        for (trip, indices) in sets.perTrip.sorted(by: { $0.key < $1.key }) { perTrip[trip] = await shot(indices) }
        var overviews: [Int: RecapKeyframe] = [:]
        for (after, indices) in sets.overviews.sorted(by: { $0.key < $1.key }) { overviews[after] = await shot(indices) }
        return RecapKeyframes(wide: wide, perTrip: perTrip, overviews: overviews, final: wide)
    }

    /// Every shot as the offline fallback, for the preview's first frames and for no network.
    static func fallback(routes: [[CLLocationCoordinate2D]], plan: RecapTimeline.Plan, pixels: CGSize = pixels) -> RecapKeyframes {
        let sets = subsets(plan: plan, count: routes.count)
        let wide = fallback(routes: routes, indices: sets.wide, pixels: pixels)
        return RecapKeyframes(wide: wide,
                              perTrip: sets.perTrip.mapValues { fallback(routes: routes, indices: $0, pixels: pixels) },
                              overviews: sets.overviews.mapValues { fallback(routes: routes, indices: $0, pixels: pixels) },
                              final: wide)
    }

    /// The fallback's fill, Android's rgb(16, 24, 34).
    static let fallbackFill = UIColor(red: 16 / 255, green: 24 / 255, blue: 34 / 255, alpha: 1)

    private static let fallbackImage: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 36, height: 64), format: format).image { context in
            fallbackFill.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 36, height: 64))
        }
    }()

    /// Android's box: 12% in from the sides, 18% from the top, 22% from the bottom.
    static func fallbackBox(_ pixels: CGSize) -> CGRect {
        CGRect(x: pixels.width * 0.12, y: pixels.height * 0.18, width: pixels.width * 0.76, height: pixels.height * 0.60)
    }

    static func fallback(routes: [[CLLocationCoordinate2D]], indices: [Int], pixels: CGSize) -> RecapKeyframe {
        func template(_ route: [CLLocationCoordinate2D]) -> [TemplateCoordinate] {
            route.map { TemplateCoordinate(latitude: $0.latitude, longitude: $0.longitude) }
        }
        let all = indices.flatMap { template(routes[$0]) }
        let projection = all.count >= 2 ? RouteProjection.fit(all, in: fallbackBox(pixels)) : nil
        var projected: [Int: [CGPoint]] = [:]
        for index in indices {
            let route = routes[index]
            projected[index] = route.count >= 2 ? (projection?.project(template(route)) ?? []) : []
        }
        let image = fallbackImage
        return RecapKeyframe(width: pixels.width, height: pixels.height, routes: { projected }, image: { image })
    }
}
