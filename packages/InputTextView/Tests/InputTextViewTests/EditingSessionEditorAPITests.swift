import Foundation
import LoomUI
import PlatformServices
#if os(macOS)
import LoomAppKit
#endif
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
        let mounted = EditorWindow(size: CGSize(width: 320, height: 120)), window = mounted.window
        let surface = try XCTUnwrap(session.makeLoomSurface())
        mounted.add(surface)
        XCTAssertIdentical(session.editorWindow, window)
        XCTAssertTrue(session.focus())
        XCTAssertIdentical(mounted.focused, session.responder)
        window.makeFirstResponder(nil)
        XCTAssertFalse(mounted.focused === session.responder)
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
        XCTAssertEqual(session.layout.lineLimit, 1)
        XCTAssertTrue(session.layout.truncatesTail)
        session.inputView.showsFocusRing = false
        XCTAssertFalse(session.inputView.showsFocusRing)
        session.inputView.appearance = .dark
        XCTAssertEqual(session.inputView.appearance, .dark)
        XCTAssertTrue(session.inputView.isDark)
        session.setEditorAccessibilityLabel("Caption")
        #if os(macOS)
        let container = session.inputView.native.textLayout.container
        XCTAssertEqual(container.maximumNumberOfLines, 1)
        XCTAssertEqual(container.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(session.inputView.native.view.focusRingType, .none)
        XCTAssertEqual(session.inputView.native.view.appearance?.name, PlatformAppearance.dark.nsAppearance.name)
        XCTAssertEqual((session.responder as? NSView)?.accessibilityLabel(), "Caption")
        #endif
    }
}
