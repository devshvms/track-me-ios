import UIKit
import XCTest
@testable import track_me_ios

/// TASK-465 (iOS): the preview's switches and the country label (SCOPE_1.9.8 §13). The same
/// composer draws the preview and the export, so what these return is what both show.
@MainActor
final class RecapComposerOptionsTests: XCTestCase {
    private let plan = RecapTimeline.plan([
        RecapTimeline.TripInput(km: 40, rank: 0),
        RecapTimeline.TripInput(km: 30, rank: 1),
    ])

    private func composer(_ trips: [RecapTrip], options: RecapComposerOptions = RecapComposerOptions()) -> RecapFrameComposer {
        let frame = RecapKeyframe(width: 4, height: 4, routes: { [:] }, image: { nil })
        let keyframes = RecapKeyframes(wide: frame, perTrip: [:], overviews: [:], final: frame)
        let text = RecapText(period: "", hookLines: [], kmUnit: "km", outroLines: [], attribution: "")
        return RecapFrameComposer(plan: plan, trips: trips, keyframes: keyframes, text: text, options: options)
    }

    private func trip(_ destination: String, flag: String = "", country: String = "") -> RecapTrip {
        RecapTrip(km: 10, persona: .cycling, destination: destination, hudLine: "", countryFlag: flag, countryName: country)
    }

    private func shot(_ i: Int) -> RecapTimeline.TripShot { plan.trips[i] }
    private func hold(_ i: Int) -> Double { (shot(i).drawEnd + shot(i).holdEnd) / 2 }
    private func drawing(_ i: Int) -> Double { (shot(i).drawStart + shot(i).drawEnd) / 2 }

    func testPillShowsOnlyDuringTheHoldAndHidesWithPlaceNamesOff() {
        let trips = [trip("🇵🇹 Lisbon"), trip("🇪🇸 Seville")]
        XCTAssertEqual(plan.trips.map(\.tripIndex).sorted(), [0, 1])
        let on = composer(trips)
        XCTAssertNil(on.destinationPill(at: drawing(0)))
        XCTAssertEqual(on.destinationPill(at: hold(0)), trips[shot(0).tripIndex].destination)
        XCTAssertEqual(on.destinationPill(at: hold(1)), trips[shot(1).tripIndex].destination)
        XCTAssertNil(on.destinationPill(at: plan.outroStart + 1))

        let off = composer(trips, options: RecapComposerOptions(showPlaceNames: false, showCountryLabel: true))
        XCTAssertNil(off.destinationPill(at: hold(0)))
        XCTAssertNil(composer([trip("  "), trip("")]).destinationPill(at: hold(0)))
    }

    func testCountryLabelFollowsTheTripOnScreenAndSwitchesWhenTheCountryChanges() {
        let trips = [trip("", flag: "🇵🇹", country: "Portugal"), trip("", flag: "🇪🇸", country: "Spain")]
        let c = composer(trips)
        XCTAssertNil(c.countryLabel(at: 0.5), "not during the hook")
        let first = trips[shot(0).tripIndex], second = trips[shot(1).tripIndex]
        XCTAssertEqual(c.countryLabel(at: drawing(0)), "\(first.countryFlag) \(first.countryName)")
        XCTAssertEqual(c.countryLabel(at: drawing(1)), "\(second.countryFlag) \(second.countryName)")
        XCTAssertNotEqual(c.countryLabel(at: drawing(0)), c.countryLabel(at: drawing(1)))
        XCTAssertNil(c.countryLabel(at: plan.outroStart + 1), "not on the end card")
    }

    func testCountryLabelHidesWithItsSwitchOffOrWhenTheCountryIsUnknown() {
        let known = [trip("", flag: "🇵🇹", country: "Portugal"), trip("", flag: "🇪🇸", country: "Spain")]
        XCTAssertNil(composer(known, options: RecapComposerOptions(showPlaceNames: true, showCountryLabel: false))
            .countryLabel(at: drawing(0)))
        XCTAssertNil(composer([trip(""), trip("")]).countryLabel(at: drawing(0)))
        // A name without a flag still reads.
        XCTAssertEqual(composer([trip("", country: "Portugal"), trip("", country: "Portugal")]).countryLabel(at: drawing(0)), "Portugal")
    }

    func testCountryLabelIsDrawnNearTheBottomOnlyWhenSwitchedOn() throws {
        let trips = [trip("", flag: "🇵🇹", country: "Portugal"), trip("", flag: "🇵🇹", country: "Portugal")]
        let on = try render(composer(trips), at: drawing(0))
        let off = try render(composer(trips, options: RecapComposerOptions(showPlaceNames: true, showCountryLabel: false)), at: drawing(0))
        let attachment = XCTAttachment(image: UIImage(cgImage: on.image))
        attachment.name = "country-label-on"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertGreaterThan(on.brightPixelsInLabelBand, 40)
        XCTAssertEqual(off.brightPixelsInLabelBand, 0)
    }

    /// Draws one frame the way the encoder does (a bottom-up bitmap context) and counts near-white
    /// pixels where §13's country label sits: centred, about 80% down.
    private func render(_ composer: RecapFrameComposer, at t: Double) throws -> (image: CGImage, brightPixelsInLabelBand: Int) {
        let w = 360, h = 640
        let context = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        composer.draw(context: context, width: CGFloat(w), height: CGFloat(h), t: t)
        let image = try XCTUnwrap(context.makeImage())
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        var bright = 0
        for row in Int(Double(h) * 0.76)..<Int(Double(h) * 0.84) {
            for col in Int(Double(w) * 0.15)..<Int(Double(w) * 0.85) {
                let i = row * w * 4 + col * 4
                if pixels[i] > 200, pixels[i + 1] > 200, pixels[i + 2] > 200 { bright += 1 }
            }
        }
        return (image, bright)
    }
}
