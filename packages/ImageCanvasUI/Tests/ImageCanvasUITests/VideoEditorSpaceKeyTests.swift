import AppKit
@testable import LoomAppKit
import Strings
import XCTest
@testable import ImageCanvasUI

final class VideoEditorSpaceKeyTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/unused-video-fixture.mp4")

    func testSpaceStaysInTheFocusedCaptionEditor() throws {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let session = EditVideoEditorSession(context: nil, url: url, edited: nil, info: nil, onCancelled: nil, completion: { _, _ in })
        defer { session.detach() }
        let surface = session.makeSurface()
        window.contentView?.addSubview(surface)
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 25))
        window.contentView?.addSubview(editor)
        let space = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: KeyboardKey.Space.rawValue))

        XCTAssertEqual(window.routeKeyDown(space, isKeyWindow: { true }), .invoked)
        XCTAssertTrue(window.makeFirstResponder(editor))
        XCTAssertEqual(window.routeKeyDown(space, isKeyWindow: { true }), .invokeNext)
    }
}
