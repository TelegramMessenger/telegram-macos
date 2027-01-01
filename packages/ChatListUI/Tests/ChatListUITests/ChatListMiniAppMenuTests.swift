import XCTest
@testable import ChatListUI

final class ChatListMiniAppMenuTests: XCTestCase {
    func testCopyKeepsSelectionForTheMountedCaption() throws {
        let button = "local.1", replacement = "local.2"
        var copied: [String] = []
        let menu = ChatListMiniAppMenu(copy: { copied.append($0) })

        menu.makeCopyItems(for: button, caption: "OPEN", x: 50).first?.handler?()
        XCTAssertTrue(copied.isEmpty)

        menu.makeCopyItems(for: button, caption: "OPEN", x: 14).first?.handler?()
        menu.makeCopyItems(for: button, caption: "OPEN", x: 50).first?.handler?()
        XCTAssertEqual(copied, ["OPEN", "OPEN"])

        menu.makeCopyItems(for: replacement, caption: "OPEN", x: 50).first?.handler?()
        menu.makeCopyItems(for: button, caption: "GO", x: 50).first?.handler?()
        menu.makeCopyItems(for: button, caption: "OPEN", x: 50).first?.handler?()
        XCTAssertEqual(copied, ["OPEN", "OPEN"])
    }

    func testCopySelectsTheFullLocalizedWord() throws {
        let button = "local.1"
        var copied: String?
        let menu = ChatListMiniAppMenu(copy: { copied = $0 })

        menu.makeCopyItems(for: button, caption: "アプリを開く", x: 0).first?.handler?()
        XCTAssertEqual(copied, "アプリを開く")
    }
}
