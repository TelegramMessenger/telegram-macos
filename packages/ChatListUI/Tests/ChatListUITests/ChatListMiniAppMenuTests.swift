import XCTest
import LoomCore
@testable import ChatListUI

final class ChatListMiniAppMenuTests: XCTestCase {
    func testCopyKeepsSelectionForTheMountedCaption() throws {
        let document = Document(nodes: [Node(kind: .text)])
        let button = try XCTUnwrap(LoomRuntime(document: document).root)
        let replacement = try XCTUnwrap(LoomRuntime(document: document).root)
        var copied: [String] = []
        let menu = ChatListMiniAppMenu(copy: { copied.append($0) })

        menu.makeCopyItem(for: button, caption: "OPEN", x: 50).handler?()
        XCTAssertTrue(copied.isEmpty)

        menu.makeCopyItem(for: button, caption: "OPEN", x: 14).handler?()
        menu.makeCopyItem(for: button, caption: "OPEN", x: 50).handler?()
        XCTAssertEqual(copied, ["OPEN", "OPEN"])

        menu.makeCopyItem(for: replacement, caption: "OPEN", x: 50).handler?()
        menu.makeCopyItem(for: button, caption: "GO", x: 50).handler?()
        menu.makeCopyItem(for: button, caption: "OPEN", x: 50).handler?()
        XCTAssertEqual(copied, ["OPEN", "OPEN"])
    }

    func testCopySelectsTheFullLocalizedWord() throws {
        let button = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .text)])).root)
        var copied: String?
        let menu = ChatListMiniAppMenu(copy: { copied = $0 })

        menu.makeCopyItem(for: button, caption: "アプリを開く", x: 0).handler?()
        XCTAssertEqual(copied, "アプリを開く")
    }
}
