import AppKit
import Colors
import ColorPalette
import FoundationUtils
import LoomCore
import TelegramTheme
import XCTest
@testable import LoomUI
@testable import ChatListUI

final class ChatListSearchFieldMacTests: XCTestCase {
    func testDraggingOverARightToLeftQueryWithANumberSelectsWithoutAnException() throws {
        #if canImport(AppKit) && compiler(>=6.4)
        if #available(macOS 27.0, *) {
            let field = ChatListSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30))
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

    func testTheMagnifierKeepsItsPointSizeAtEveryBackingScale() {
        TestTheme.scaledOnce
        for scale in [1, 2] as [CGFloat] {
            let style = ChatListSearchField.style(theme.search, imageScale: scale)
            XCTAssertEqual(style.imageScale, scale)
            let view = LoomSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30), style: style)
            XCTAssertEqual(view.icon.frame.size, themeImage(.iconSearchField).size)
            XCTAssertEqual(view.clear.frame.size, themeImage(.iconSearchClear).size)
        }
    }

    func testOpeningKeepsCaretAtPlaceholder() throws {
        TestTheme.scaledOnce
        let field = ChatListSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30))
        field.place(1, hint: "Search (⌘K)")
        let view = field.searchView, window = TestWindow.hosting(view)
        window.makeKeyAndOrderFront(nil)
        view.updateNow()
        let renderer = offscreenRenderer(for: window)
        defer { withExtendedLifetime(renderer) { window.close() } }
        let text = try XCTUnwrap(field.loom.textInput.layer), root = try XCTUnwrap(view.layer)
        let placeholder = try XCTUnwrap(view.attachmentLayers(id: "search-placeholder").first)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        let start = text.convert(text.bounds, to: root).minX
        view.onEmit?("searchFocus", [])
        XCTAssertTrue(field.loom.isResponder)
        for _ in 0..<18 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0 / 60))
            let editor = try XCTUnwrap(text.presentation()), label = try XCTUnwrap(placeholder.presentation())
            let space = try XCTUnwrap(root.presentation())
            let x = editor.convert(editor.bounds, to: space).minX
            XCTAssertLessThanOrEqual(x, start + 0.5)
            XCTAssertEqual(x + 2, label.convert(label.bounds, to: space).minX, accuracy: 1)
        }
        XCTAssertLessThan(text.convert(text.bounds, to: root).minX, start)
    }
}
