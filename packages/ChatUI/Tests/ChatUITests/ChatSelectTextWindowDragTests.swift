import XCTest
import AppKit
@testable import ChatUI

final class ChatSelectTextWindowDragTests: XCTestCase {
    private final class StaticView: NSView {
        override var mouseDownCanMoveWindow: Bool {
            return false
        }
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
    }

    private func makeWindow(_ styleMask: NSWindow.StyleMask) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 400, height: 300), styleMask: styleMask, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func titlebarPoint(_ window: NSWindow) -> NSPoint {
        return NSPoint(x: window.frame.width / 2, y: window.frame.height - 4)
    }

    func testTitlebarDragRegionOfFullSizeContentWindowDoesNotStartSelection() {
        let window = makeWindow([.titled, .resizable, .fullSizeContentView])
        let point = titlebarPoint(window)
        XCTAssertFalse(window.contentLayoutRect.contains(point))
        XCTAssertTrue(chatTextSelectionStartsInWindowDragRegion(window, location: point, hitView: NSView()))
    }

    func testContentAreaStartsSelection() {
        let window = makeWindow([.titled, .resizable, .fullSizeContentView])
        let point = NSPoint(x: window.contentLayoutRect.midX, y: window.contentLayoutRect.midY)
        XCTAssertFalse(chatTextSelectionStartsInWindowDragRegion(window, location: point, hitView: NSView()))
    }

    func testViewThatCannotMoveWindowStartsSelection() {
        let window = makeWindow([.titled, .resizable, .fullSizeContentView])
        let point = titlebarPoint(window)
        XCTAssertFalse(chatTextSelectionStartsInWindowDragRegion(window, location: point, hitView: StaticView()))
        XCTAssertFalse(chatTextSelectionStartsInWindowDragRegion(window, location: point, hitView: nil))
    }

    func testWindowsWithoutTitlebarDragRegionStartSelection() {
        let regular = makeWindow([.titled, .resizable])
        XCTAssertFalse(chatTextSelectionStartsInWindowDragRegion(regular, location: titlebarPoint(regular), hitView: NSView()))

        let fixed = makeWindow([.titled, .resizable, .fullSizeContentView])
        fixed.isMovable = false
        XCTAssertFalse(chatTextSelectionStartsInWindowDragRegion(fixed, location: titlebarPoint(fixed), hitView: NSView()))
    }

    func testWindowMoveAfterMouseDownIsDetected() {
        let window = makeWindow([.titled, .resizable, .fullSizeContentView])
        let origin = window.frame.origin
        XCTAssertFalse(chatTextSelectionWindowDidMove(from: nil, in: window))
        XCTAssertFalse(chatTextSelectionWindowDidMove(from: origin, in: window))
        window.setFrameOrigin(NSPoint(x: origin.x + 40, y: origin.y + 20))
        XCTAssertTrue(chatTextSelectionWindowDidMove(from: origin, in: window))
    }
}
