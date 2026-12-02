import XCTest
import Cocoa
@testable import WalletUI

final class WalletHomeGramTipTests: XCTestCase {
    private let card = NSRect(x: 0, y: 0, width: 360, height: 220)

    func testTooltipCentersOverTheGramIconAndSitsAboveIt() {
        let icon = NSRect(x: 170, y: 60, width: 20, height: 20)
        let layout = WalletHomeGramTipLayout.make(cardFrame: card, icon: icon, textSize: CGSize(width: 180, height: 14))
        XCTAssertEqual(layout.width, 202)
        XCTAssertEqual(layout.height, 26)
        XCTAssertEqual(layout.x, 180 - 101)
        XCTAssertEqual(layout.y, 64 - 10 - 26)
        XCTAssertEqual(layout.arrowX, floor(180 - 9) - layout.x)
    }

    func testTooltipStaysTenPointsInsideTheCard() {
        let left = WalletHomeGramTipLayout.make(cardFrame: card, icon: NSRect(x: 0, y: 60, width: 20, height: 20), textSize: CGSize(width: 180, height: 14))
        XCTAssertEqual(left.x, 10)
        XCTAssertEqual(left.arrowX, floor(10 - 9) - 10)
        let right = WalletHomeGramTipLayout.make(cardFrame: card, icon: NSRect(x: 340, y: 60, width: 20, height: 20), textSize: CGSize(width: 180, height: 14))
        XCTAssertEqual(right.x, 360 - 10 - 202)
    }

    func testArrowColorFollowsTheBodyGradient() {
        var layout = WalletHomeGramTipLayout(x: 0, y: 0, width: 100, height: 26, arrowX: -9)
        XCTAssertEqual(layout.arrowColor, "#47bafe")
        layout.arrowX = 91
        XCTAssertEqual(layout.arrowColor, "#44b5ff")
    }

    func testPresentationLimitIsThreeToFivePerAccount() {
        XCTAssertEqual(WalletHomeGramTipLayout.presentationLimit(peerId: 0), 3)
        XCTAssertEqual(WalletHomeGramTipLayout.presentationLimit(peerId: 1), 4)
        XCTAssertEqual(WalletHomeGramTipLayout.presentationLimit(peerId: -2), 5)
        XCTAssertEqual(WalletHomeGramTipLayout.presentationLimit(peerId: 3), 3)
    }
}
