import AppKit
import XCTest
@testable import ChatListUI

final class ChatListColorHexTests: XCTestCase {
    func testChatListChromeHexFormatting() {
        XCTAssertEqual(ChatListChromeLoomLibrary.hex(NSColor(srgbRed: 1, green: 0, blue: 0.5, alpha: 0.8)), "#ff0080cc")
        XCTAssertEqual(ChatListChromeLoomLibrary.hex(NSColor(srgbRed: -0.2, green: 1.5, blue: 0, alpha: 1)), "#00ff00ff")
        XCTAssertEqual(ChatListChromeLoomLibrary.hex(.white), "#ffffffff")
        XCTAssertEqual(ChatListChromeLoomLibrary.hex(.black), "#000000ff")
        XCTAssertEqual(ChatListChromeLoomLibrary.hex(.clear), "#00000000")
    }
}
