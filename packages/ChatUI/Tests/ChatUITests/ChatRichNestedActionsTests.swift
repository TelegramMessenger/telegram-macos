import TelegramCore
import XCTest
@testable import ChatMessageContent
@testable import ChatUI

final class ChatRichNestedActionsTests: ChatUITestCase {
    func testTornBackdrop() throws {
        let bubble = CGRect(x: 12, y: 10, width: 300, height: 200)
        let bands = [CGRect(x: 0, y: 40, width: 260, height: 20), CGRect(x: 0, y: 75, width: 260, height: 20)]
        let incoming = try XCTUnwrap(ChatLoomDrawnRichText.tornBackdrop(bands: bands, incoming: true, bubble: bubble, richTop: 20))
        let outgoing = try XCTUnwrap(ChatLoomDrawnRichText.tornBackdrop(bands: bands, incoming: false, bubble: bubble, richTop: 20))
        XCTAssertTrue(incoming.frame == bubble && incoming.custom == "tornBackdrop" && incoming.images.isEmpty && incoming.extra["width"] == outgoing.extra["width"])
        XCTAssertEqual(incoming.extra["solids"], .list([.record(["y": .double(0), "h": .double(40)]), .record(["y": .double(115), "h": .double(85)])]))
        XCTAssertEqual(try XCTUnwrap(incoming.extra["left"]?.asDouble) - (try XCTUnwrap(outgoing.extra["left"]?.asDouble)), 6)
        XCTAssertNil(ChatLoomDrawnRichText.tornBackdrop(bands: [], incoming: true, bubble: bubble, richTop: 20))
    }
}
