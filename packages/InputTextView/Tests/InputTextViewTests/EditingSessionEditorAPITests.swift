import PlatformServices
import AppKit
import InputView
import XCTest
@testable import InputTextView

final class EditingSessionEditorAPITests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func testFocusAndResponderFollowTheMountedEditor() throws {
        let session = InputEditingSession(size: NSSize(width: 300, height: 80))
        XCTAssertFalse(session.focus())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let surface = try XCTUnwrap(session.makeLoomSurface())
        window.contentView?.addSubview(surface)
        XCTAssertIdentical(session.editorWindow, window)
        XCTAssertTrue(session.focus())
        XCTAssertIdentical(window.firstResponder, session.responder)
        window.makeFirstResponder(nil)
        XCTAssertFalse(window.firstResponder === session.responder)
    }

    func testEditingStateSelectionAndMarkedTextGoThroughTheSession() {
        let session = InputEditingSession(size: NSSize(width: 300, height: 80))
        session.set(ChatTextInputState(inputText: "hello", selectionRange: 5 ..< 5, attributes: []))
        XCTAssertEqual(session.editorString, "hello")
        XCTAssertEqual(session.textStorage.string, "hello")
        session.select(NSRange(location: 1, length: 2))
        XCTAssertEqual(session.selectedRange, NSRange(location: 1, length: 2))
        session.select(NSRange(location: 5, length: 0))
        session.typeText("!")
        XCTAssertEqual(session.editorString, "hello!")
        session.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(session.hasMarkedText)
        session.unmarkText()
        XCTAssertFalse(session.hasMarkedText)

        session.isEditable = false
        XCTAssertFalse(session.isEditable)
        session.isSelectable = false
        XCTAssertFalse(session.isSelectable)
        (session.layout.lineLimit, session.layout.truncatesTail) = (1, true)
        let container = session.inputView.native.textLayout.container
        XCTAssertEqual(container.maximumNumberOfLines, 1)
        XCTAssertEqual(container.lineBreakMode, .byTruncatingTail)
        session.inputView.showsFocusRing = false
        XCTAssertEqual(session.inputView.native.view.focusRingType, .none)
        session.inputView.appearance = .dark
        XCTAssertEqual(session.inputView.native.view.appearance?.name, PlatformAppearance.dark.nsAppearance.name)
        session.setEditorAccessibilityLabel("Caption")
        XCTAssertEqual((session.responder as? NSView)?.accessibilityLabel(), "Caption")
    }
}
