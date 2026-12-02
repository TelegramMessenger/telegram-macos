import AppKit
import ChatUI
import LoomCompiler
import LoomCore
import LoomWidgets
import TGUIKit
import XCTest

private final class ChatWidgetTestWindow: Window {
    var active = true
    override var isKeyWindow: Bool { active }
    override var occlusionState: NSWindow.OcclusionState { [.visible] }
}

final class ChatWidgetKeyboardTests: XCTestCase {
    func testClickRoutesGameKeysAndReturnsTheDraftOnEscape() throws {
        _ = NSApplication.shared
        let window = ChatWidgetTestWindow(contentRect: NSRect(x: 20, y: 20, width: 360, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let draft = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 40))
        draft.string = "unfinished message"
        content.addSubview(draft)
        let host = LoomWidgetHostView(frame: NSRect(x: 0, y: 44, width: 360, height: 116))
        content.addSubview(host)
        let document = try LoomCompiler.compile("""
        state last = ""
        state held = false
        on key(code, down) { last = code; held = down }
        Physics { Circle().frame(width: 16, height: 16).body(.dynamic) }
        """, trust: .untrusted)
        let session = LoomWidgetSession(document: document, state: [:], theme: .light, locale: "en", canRequest: false, ask: { _ in }, request: { _, _ in })
        let view = session.makeView(width: 360)
        host.display(view)
        host.returnToInput = { window.makeFirstResponder(draft) }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(draft)
        func click(_ p: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
        }
        func key(_ code: UInt16, _ text: String, _ type: NSEvent.EventType = .keyDown, flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        try click(CGPoint(x: 40, y: 95))
        XCTAssertTrue(window.firstResponder === view)
        window.set(responder: { draft }, with: draft, priority: .high)
        var shortcuts = 0
        window.set(handler: { _ in shortcuts += 1; return .invoked }, with: draft, for: .A, priority: .high, modifierFlags: .command)
        for (code, text, name) in [(UInt16(124), "", "right"), (0, "a", "a"), (49, " ", "space")] {
            window.sendEvent(try key(code, text))
            XCTAssertEqual(view.runtime.value(of: "last"), .string(name))
            XCTAssertEqual(view.runtime.value(of: "held"), .bool(true))
            window.sendEvent(try key(code, text, .keyUp))
            XCTAssertEqual(view.runtime.value(of: "held"), .bool(false))
        }
        window.sendEvent(try key(0, "a", flags: .command))
        XCTAssertEqual(shortcuts, 1)
        window.sendEvent(try key(53, ""))
        XCTAssertEqual(view.runtime.value(of: "last"), .string("escape"))
        XCTAssertTrue(window.firstResponder === draft)
        XCTAssertEqual(draft.string, "unfinished message")
        try click(CGPoint(x: 40, y: 95))
        try click(CGPoint(x: 10, y: 12))
        XCTAssertFalse(window.firstResponder === view)
        try click(CGPoint(x: 40, y: 95))
        window.sendEvent(try key(0, "a"))
        host.setInViewport(false)
        XCTAssertFalse(window.firstResponder === view)
        XCTAssertFalse(view.frameClockRunning)
        XCTAssertEqual(view.runtime.value(of: "held"), .bool(false))
        host.setInViewport(true)
        try click(CGPoint(x: 40, y: 95))
        window.sendEvent(try key(49, " "))
        window.active = false
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(window.firstResponder === view)
        XCTAssertFalse(view.frameClockRunning)
        XCTAssertEqual(view.runtime.value(of: "held"), .bool(false))
    }
}
