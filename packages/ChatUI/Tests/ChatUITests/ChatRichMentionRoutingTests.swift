import AppKit
import XCTest
import InstantPageRendering
@testable import ChatUI

final class ChatRichMentionRoutingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testInvalidRichMentionRemainsPlainText() {
        for value: Int64 in [0, -1, Int64.min, 1 << 52, Int64.max] {
            let text = instantPageText(.textMentionName(text: .plain("Alice"), peerId: value), styleStack: InstantPageTextStyleStack())
            XCTAssertEqual(text.string, "Alice")
            let routed = text.spans.contains { $0.url != nil }
            XCTAssertFalse(routed, "Impossible user ID must not create an active profile link")
        }
    }
}
