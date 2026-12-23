import XCTest
import LoomAppKit; import FoundationUtils; import Colors
import ColorPalette
import LoomCore
import TelegramTheme
@testable import LoomUI
@testable import ChatListUI

final class ChatListSearchFieldTests: XCTestCase {
    func testTheHeaderSlotIsTheLoomDrawnFieldAroundTheNativeEditor() {
        let field = ChatListSearchField(frame: NSMakeRect(10, 0, 280, 30), searchTheme: nil, imageScale: System.backingScale)
        XCTAssertTrue(field.searchView is LoomView)
        XCTAssertNil(field.loom.host)
        XCTAssertEqual(field.searchView.frame, NSMakeRect(10, 0, 280, 30))
        field.searchView.frame = NSMakeRect(10, 0, 300, 30)
        XCTAssertEqual(field.searchView.frame, NSMakeRect(10, 0, 300, 30))
    }

    func testEmbeddingTheFieldPreservesTheQueryAndRestoresTheStyle() throws {
        let field = ChatListSearchField(frame: NSMakeRect(0, 0, 280, 30), searchTheme: nil, imageScale: System.backingScale)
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
        let field = ChatListSearchField(frame: NSMakeRect(0, 0, 280, 30), searchTheme: nil, imageScale: System.backingScale)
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

    func testDraggingOverARightToLeftQueryWithANumberSelectsWithoutAnException() throws {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            let field = ChatListSearchField(frame: NSMakeRect(0, 0, 280, 30), searchTheme: nil, imageScale: System.backingScale)
            let input = field.loom.textInput
            input.string = "hi \u{648} 2026"
            input.layoutManager?.ensureLayout(for: input.textContainer!)
            let dataSource = try XCTUnwrap(input.textSelectionManager?.textSelectionDataSource)
            let navigation = NSTextSelectionNavigation(dataSource: dataSource)
            let start = dataSource.documentRange.location
            let points = stride(from: 0.0, through: 80, by: 4).map { CGPoint(x: $0, y: 8) }
            for pressed in points {
                let anchors = navigation.textSelections(interactingAt: pressed, inContainerAt: start, anchors: [], modifiers: [], selecting: true, bounds: .zero)
                for released in points {
                    XCTAssertFalse(navigation.textSelections(interactingAt: released, inContainerAt: start, anchors: anchors, modifiers: .extend, selecting: false, bounds: .zero).isEmpty)
                }
            }
            return
        }
        #endif
        throw XCTSkip("The text selection manager requires macOS 27")
    }

    func testTheBoxPlacementReachesTheChromeDocument() throws {
        let field = ChatListSearchField(frame: NSMakeRect(0, 0, 280, 30), searchTheme: nil, imageScale: System.backingScale)
        let chrome = try XCTUnwrap(field.searchView as? LoomView)
        field.place(3)
        XCTAssertEqual(chrome.runtime.value(of: "placement"), .double(3))
        field.place(1)
        XCTAssertEqual(chrome.runtime.value(of: "placement"), .double(1))
    }

    func testTheMagnifierKeepsItsPointSizeAtEveryBackingScale() {
        UITestBootstrap.install()
        for scale in [1, 2] as [CGFloat] {
            let style = ChatListSearchField.style(theme.search, imageScale: scale)
            XCTAssertEqual(style.imageScale, scale)
            let view = LoomSearchField(frame: NSMakeRect(0, 0, 280, 30), style: style)
            XCTAssertEqual(view.icon.frame.size, TelegramThemeHooks.shared.image(.iconSearchField).size)
            XCTAssertEqual(view.clear.frame.size, TelegramThemeHooks.shared.image(.iconSearchClear).size)
        }
    }
}
