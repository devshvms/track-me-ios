import CoreLocation
import UIKit
import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): walks, runs and short rides become route cards at their city (SCOPE_1.9.8 §13),
/// drawn like Android's: the place, the route shape with gaps dashed, and the km counter.
@MainActor
final class RecapRouteCardTests: XCTestCase {
    private let plan = RecapTimeline.plan([RecapTimeline.TripInput(km: 4, rank: 0), RecapTimeline.TripInput(km: 3, rank: 1)])

    func testCardShapeFitsTheUnitBoxKeepsProportionsAndIndices() throws {
        // About 2 km east, 1 km north at the equator, split by a gap.
        let route = RecapRoute(runs: [[CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.009, longitude: 0.009)],
                                      [CLLocationCoordinate2D(latitude: 0.009, longitude: 0.018)]],
                               placeStart: nil, placeEnd: nil)
        let shape = try XCTUnwrap(route.cardShape)
        XCTAssertEqual(shape.count, route.flattened.points.count)
        for p in shape {
            XCTAssertGreaterThanOrEqual(p.x, 0.08 - 1e-9); XCTAssertLessThanOrEqual(p.x, 0.92 + 1e-9)
            XCTAssertGreaterThanOrEqual(p.y, 0.08 - 1e-9); XCTAssertLessThanOrEqual(p.y, 0.92 + 1e-9)
        }
        let width = shape.map(\.x).max()! - shape.map(\.x).min()!
        let height = shape.map(\.y).max()! - shape.map(\.y).min()!
        XCTAssertEqual(width, 0.84, accuracy: 1e-6, "the long side fills the box")
        XCTAssertEqual(height / width, 0.5, accuracy: 0.01, "one scale for both axes")
        XCTAssertLessThan(shape[1].y, shape[0].y, "north is up")
        XCTAssertNil(RecapRoute(runs: [[CLLocationCoordinate2D(latitude: 1, longitude: 1)]], placeStart: nil, placeEnd: nil).cardShape)
    }

    func testCardTitleIsThePlaceOrTheDateLine() {
        let trip = RecapTrip(km: 4, persona: .walk, destination: "🇵🇹 Lisbon", hudLine: "Sun 6 Dec · Walk", isRouteCard: true)
        XCTAssertEqual(composer([trip, trip]).routeCardTitle(trip), "🇵🇹 Lisbon")
        XCTAssertEqual(composer([trip, trip], options: RecapComposerOptions(showPlaceNames: false, showCountryLabel: true)).routeCardTitle(trip),
                       "Sun 6 Dec · Walk")
        let unknown = RecapTrip(km: 4, persona: .walk, destination: " ", hudLine: "Sun 6 Dec · Walk", isRouteCard: true)
        XCTAssertEqual(composer([unknown, unknown]).routeCardTitle(unknown), "Sun 6 Dec · Walk")
    }

    func testACardTripHasNoMapPillAndDrawsItsRouteInThePersonaColour() throws {
        let shape = [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.5, y: 0.4), CGPoint(x: 0.9, y: 0.1)]
        let card = RecapTrip(km: 4, persona: .run, destination: "🇵🇹 Lisbon", hudLine: "", isRouteCard: true, cardShape: shape)
        let c = composer([card, card])
        let hold = (plan.trips[0].drawEnd + plan.trips[0].holdEnd) / 2
        XCTAssertNil(c.destinationPill(at: hold), "the card's title carries the place")

        let w = 360, h = 640
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(context: context, width: CGFloat(w), height: CGFloat(h), t: hold)
        let attachment = XCTAttachment(image: UIImage(cgImage: try XCTUnwrap(context.makeImage())))
        attachment.name = "route-card"
        attachment.lifetime = .keepAlways
        add(attachment)
        let px = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var coloured = 0
        // The card's shape box: centred, from about 34% down.
        for row in Int(Double(h) * 0.38)..<Int(Double(h) * 0.56) {
            for col in Int(Double(w) * 0.3)..<Int(Double(w) * 0.7) {
                let i = row * w * 4 + col * 4
                let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
                if max(r, g, b) - min(r, g, b) > 80 { coloured += 1 }
            }
        }
        XCTAssertGreaterThan(coloured, 100, "the route line in the persona colour")
    }

    private func composer(_ trips: [RecapTrip], options: RecapComposerOptions = RecapComposerOptions()) -> RecapFrameComposer {
        let frame = RecapKeyframe(width: 4, height: 4, routes: { [:] }, image: { nil })
        let keyframes = RecapKeyframes(wide: frame, perTrip: [:], overviews: [:], final: frame)
        let text = RecapText(period: "", hookLines: [], kmUnit: "km", outroLines: [], attribution: "")
        return RecapFrameComposer(plan: plan, trips: trips, keyframes: keyframes, text: text, options: options)
    }
}
