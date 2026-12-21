import XCTest
@testable import track_me_ios

/// SCOPE_1.9.6 §11: Edit details enforces 3 figures on the postcard and stickers, 4 on the receipt.
final class ShareCardChoicesTests: XCTestCase {
    private let all = Set(ShareCardField.allCases)

    func testAPostcardTakesThreeFiguresAndAReceiptFour() {
        var choices = ShareCardChoices()
        XCTAssertFalse(choices.canAdd(.elevationGain, supported: all))
        choices.setField(.elevationGain, on: true, supported: all)
        XCTAssertEqual(choices.fields, [.distance, .movingTime, .effort])
        choices.composition = .receipt
        XCTAssertTrue(choices.canAdd(.elevationGain, supported: all))
        choices.setField(.elevationGain, on: true, supported: all)
        XCTAssertEqual(choices.shownFields(supported: all), [.distance, .movingTime, .effort, .elevationGain])
        XCTAssertFalse(choices.canAdd(.fastestSplit, supported: all))
        // A field already on can always be switched off.
        XCTAssertTrue(choices.canAdd(.distance, supported: all))
    }

    func testOnlyFiguresTheActivityHasCountTowardTheLimit() {
        var choices = ShareCardChoices()
        let noMovingTime = all.subtracting([.movingTime])
        XCTAssertTrue(choices.canAdd(.elevationGain, supported: noMovingTime))
        choices.setField(.elevationGain, on: true, supported: noMovingTime)
        XCTAssertEqual(choices.shownFields(supported: noMovingTime), [.distance, .effort, .elevationGain])
    }

    func testLeavingTheReceiptKeepsTheFirstThreeSoEveryOnToggleDraws() {
        var choices = ShareCardChoices(composition: .receipt)
        choices.setField(.elevationGain, on: true, supported: all)
        choices.composition = .photoStickers
        choices.fitFields(supported: all)
        XCTAssertEqual(choices.fields, [.distance, .movingTime, .effort])
        XCTAssertEqual(choices.shownFields(supported: all), choices.fields)
    }
}
