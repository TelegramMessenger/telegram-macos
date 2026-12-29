import XCTest
import LoomCore
@testable import ChatListUI

final class ChatListMiniAppMenuTests: XCTestCase {
    func testCopyKeepsSelectionForTheMountedCaption() throws {
        let document = Document(nodes: [Node(kind: .text)])
        let button = try XCTUnwrap(LoomRustSession(document: document).root)
        let replacement = try XCTUnwrap(LoomRustSession(document: document).root)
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
        let button = try XCTUnwrap(LoomRustSession(document: Document(nodes: [Node(kind: .text)])).root)
        var copied: String?
        let menu = ChatListMiniAppMenu(copy: { copied = $0 })

        menu.makeCopyItems(for: button, caption: "アプリを開く", x: 0).first?.handler?()
        XCTAssertEqual(copied, "アプリを開く")
    }
}
