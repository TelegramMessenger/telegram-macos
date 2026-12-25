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
        UITestBootstrap.install()
        for scale in [1, 2] as [CGFloat] {
            let style = ChatListSearchField.style(theme.search, imageScale: scale)
            XCTAssertEqual(style.imageScale, scale)
            let view = LoomSearchField(frame: CGRect(x: 0, y: 0, width: 280, height: 30), style: style)
            XCTAssertEqual(view.icon.frame.size, TelegramThemeHooks.shared.image(.iconSearchField).size)
            XCTAssertEqual(view.clear.frame.size, TelegramThemeHooks.shared.image(.iconSearchClear).size)
        }
    }
}
