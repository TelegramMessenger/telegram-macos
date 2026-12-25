import XCTest
import FoundationUtils; import Colors
import ColorPalette
import LoomCore
import TelegramTheme
@testable import LoomUI
@testable import ChatListUI

final class ChatListSearchFieldTests: XCTestCase {
    override func setUp() { super.setUp(); UITestBootstrap.install() }

    func testTheHeaderSlotIsTheLoomDrawnFieldAroundTheNativeEditor() {
        let field = ChatListSearchField(frame: CGRect(x: 10, y: 0, width: 280, height: 30))
        XCTAssertTrue(field.searchView is LoomView)
        #if canImport(AppKit)
        XCTAssertNil(field.loom.host)
        #endif
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 280, height: 30))
        field.searchView.frame = CGRect(x: 10, y: 0, width: 300, height: 30)
        XCTAssertEqual(field.searchView.frame, CGRect(x: 10, y: 0, width: 300, height: 30))
    }

    func testEmbeddingTheFieldPreservesTheQueryAndRestoresTheStyle() throws {
        let field = ChatListSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30))
        let view = field.loom
        let background = view.style.background
        field.setString("hello")
        field.embeddedInPill = true
        XCTAssertTrue(view.isLeftOriented)
        XCTAssertEqual(view.style.background.alpha, 0)
        field.embeddedInPill = false
        XCTAssertFalse(view.isLeftOriented)
        XCTAssertEqual(view.style.background, background)
        XCTAssertEqual(field.query, "hello")
    }

    func testTheFieldReportsQueryAndFocusThroughLoom() {
        let field = ChatListSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30))
        field.setString("hello")
        XCTAssertEqual(field.query, "hello")
        XCTAssertFalse(field.isEmpty)
        field.change(state: .Focus, false)
        XCTAssertEqual(field.state, .Focus)
        field.cancelSearch()
        XCTAssertEqual(field.query, "")
        field.cancel(false)
        XCTAssertEqual(field.state, .None)
    }

    func testTheBoxPlacementReachesTheChromeDocument() throws {
        let field = ChatListSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30))
        let chrome = try XCTUnwrap(field.searchView as? LoomView)
        field.place(3)
        XCTAssertEqual(chrome.runtime.value(of: "placement"), .double(3))
        field.place(1)
        XCTAssertEqual(chrome.runtime.value(of: "placement"), .double(1))
    }
}
