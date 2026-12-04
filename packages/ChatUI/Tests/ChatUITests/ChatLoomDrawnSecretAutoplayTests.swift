import AppKit
import TelegramCore
import XCTest
@testable import ChatUI

final class ChatLoomDrawnSecretAutoplayTests: XCTestCase {
    func testSecretVideosNeverAutoplayOverTheirBlur() {
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: true, timeout: viewOnceTimeout))
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: true, timeout: 120))
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: 10))
        XCTAssertTrue(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: nil))
        XCTAssertTrue(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: 120))
    }
}
