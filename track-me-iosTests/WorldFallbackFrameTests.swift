import UIKit
import XCTest
@testable import track_me_ios

final class WorldFallbackFrameTests: XCTestCase {
    private func manifest() throws -> WorldFallbackManifest {
        try XCTUnwrap(WorldFallbackFrame.manifest(bundle: Bundle(for: WorldHostController.self)), "the manifest ships in the app")
    }

    func testEveryCountryMonthAndHourNamesAFrameThatShipsAndDecodes() throws {
        let manifest = try manifest()
        let bundle = Bundle(for: WorldHostController.self)
        var names = Set<String>()
        for country in Array(manifest.countries.keys) + ["US", "JP", "DE", "GB"] {
            for month in 0..<12 {
                for hour in [0.0, 6.0, 7.0, 12.0, 18.0, 23.5] {
                    names.insert(try XCTUnwrap(manifest.frameName(country: country, month: month, hour: hour), "\(country) \(month) \(hour)"))
                }
            }
        }
        XCTAssertEqual(names.count, 16, "8 seasons × day and night")
        for name in names {
            let url = try XCTUnwrap(bundle.url(forResource: (name as NSString).deletingPathExtension, withExtension: "webp"), name)
            XCTAssertNotNil(UIImage(contentsOfFile: url.path), "\(name) decodes")
        }
    }

    func testSeasonsFollowTheWorldsOwnTable() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest.frameName(country: "IN", month: 6, hour: 12), "monsoon-day.webp")
        XCTAssertEqual(manifest.frameName(country: "in", month: 0, hour: 12), "winterMild-day.webp")
        XCTAssertEqual(manifest.frameName(country: "BR", month: 6, hour: 12), "winterMild-day.webp", "southern winter")
        XCTAssertEqual(manifest.frameName(country: "US", month: 0, hour: 12), "winterSnow-day.webp", "any other country takes the northern table")
        XCTAssertEqual(manifest.frameName(country: "JP", month: 6, hour: 23), "summer-night.webp")
    }

    func testWinterSeasonsHaveTheShorterDay() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest.frameName(country: "US", month: 0, hour: 6.5), "winterSnow-night.webp", "before the 6.8 winter sunrise")
        XCTAssertEqual(manifest.frameName(country: "US", month: 6, hour: 6.5), "summer-day.webp", "after the 5.8 sunrise")
        XCTAssertEqual(manifest.frameName(country: "US", month: 0, hour: 17.8), "winterSnow-night.webp", "after the 17.6 winter sunset")
        XCTAssertEqual(manifest.frameName(country: "US", month: 6, hour: 17.8), "summer-day.webp")
    }

    func testAnUnknownManifestVersionOrBrokenFileGivesNoFrame() {
        XCTAssertNil(WorldFallbackManifest.decode(Data("{".utf8)))
        let v2 = #"{"version":2,"defaultCountry":"ZZ","countries":{},"dayBounds":{},"frames":{}}"#
        XCTAssertNil(WorldFallbackManifest.decode(Data(v2.utf8)))
    }
}
