import AppKit
import TelegramTheme
import XCTest
@testable import ChatUI

final class ChatCompactCallCardArrowTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testSuccessfulCallsAlwaysUseTheGreenOutgoingArrowAndFailedOnesFollowTheDirection() {
        let colors = theme.colors
        for incoming in [false, true] {
            for outgoing in [false, true] {
                let ok = ChatCompactCallCard.arrowStyle(outgoing: outgoing, failed: false, bubbled: true, incoming: incoming, colors: colors)
                XCTAssertEqual(ok.name, "Icon_MessageCallOutgoing")
                XCTAssertEqual(ok.color, colors.greenBubble_outgoing)
                let list = ChatCompactCallCard.arrowStyle(outgoing: outgoing, failed: false, bubbled: false, incoming: incoming, colors: colors)
                XCTAssertEqual(list.name, "Icon_MessageCallOutgoing")
                XCTAssertEqual(list.color, colors.greenUI)
            }
        }
        let missed = ChatCompactCallCard.arrowStyle(outgoing: false, failed: true, bubbled: true, incoming: true, colors: colors)
        XCTAssertEqual(missed.name, "Icon_MessageCallIncoming")
        XCTAssertEqual(missed.color, colors.redBubble_incoming)
        let cancelled = ChatCompactCallCard.arrowStyle(outgoing: true, failed: true, bubbled: false, incoming: false, colors: colors)
        XCTAssertEqual(cancelled.name, "Icon_MessageCallOutgoing")
        XCTAssertEqual(cancelled.color, colors.redUI)
    }

    func testTheArrowSitsFourPointsAboveTheBottomOfTheCard() {
        XCTAssertEqual(ChatCompactCallCard.arrowY(containerHeight: 36, arrowHeight: 10), 22)
    }
}
