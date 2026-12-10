import AppKit
import XCTest
import Postbox
import TelegramCore
import InstantPageRendering
@testable import ChatUI

final class ChatRichMentionRoutingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testInvalidRichMentionRemainsPlainText() {
        for value: Int64 in [0, -1, Int64.min, 1 << 52, Int64.max] {
            let text = attributedStringForRichText(.textMentionName(text: .plain("Alice"), peerId: value), styleStack: InstantPageTextStyleStack())
            XCTAssertEqual(text.string, "Alice")
            var routed = false
            text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, _, _ in
                if attributes.values.contains(where: { $0 is InstantPageUrlItem }) { routed = true }
            }
            XCTAssertFalse(routed, "Impossible user ID must not create an active profile link")
        }
    }
}
