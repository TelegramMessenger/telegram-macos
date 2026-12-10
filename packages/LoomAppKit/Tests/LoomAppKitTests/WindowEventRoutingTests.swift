import AppKit
import KeyboardKey
import XCTest
@testable import LoomAppKit

final class WindowEventRoutingTests: XCTestCase {
    static let behaviour = [
        "while the focused text view has marked text, plain keys skip the window handlers and reach the input method: testComposingInputMethodKeepsPlainKeys",
        "Escape and Command, Control or Option combinations still reach the window handlers during a composition: testComposingInputMethodKeepsPlainKeys",
        "without marked text the window handlers run as before: testComposingInputMethodKeepsPlainKeys",
        "a Control-Command press starts the system window drag only when NSWindowShouldDragOnGesture is on and the window is movable: testControlCommandPressStartsTheSystemDragOnlyWhenEnabled",
        "a plain Control press still reaches the window's mouse handlers, which open the context menu: testControlPressStillReachesMouseHandlers",
        "the whole Control-Command press, drag and release goes to AppKit, not to the app's mouse handlers, while the setting is on: testControlCommandGestureSkipsTheAppMouseHandlers",
    ]

    func testComposingInputMethodKeepsPlainKeys() throws {
        let (window, textView) = makeWindowWithEditor()
        defer { window.close() }
        let owner = NSObject()
        var calls: [String] = []
        for (name, key) in [("down", KeyboardKey.DownArrow), ("up", .UpArrow), ("return", .Return), ("space", .Space), ("escape", .Escape), ("delete", .Delete)] {
            window.set(handler: { _ in
                calls.append(name)
                return .invoked
            }, with: owner, for: key, priority: .modal)
        }

        textView.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(textView.hasMarkedText())
        for key in [KeyboardKey.DownArrow, .UpArrow, .Return, .Space, .Delete] {
            XCTAssertEqual(window.routeKeyDown(try self.key(key, in: window), isKeyWindow: { true }), .invokeNext)
        }
        XCTAssertEqual(window.routeKeyDown(try self.key(.DownArrow, in: window, modifiers: .shift), isKeyWindow: { true }), .invokeNext)
        XCTAssertEqual(calls, [])

        XCTAssertEqual(window.routeKeyDown(try key(.Escape, in: window), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(window.routeKeyDown(try key(.DownArrow, in: window, modifiers: .command), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(window.routeKeyDown(try key(.UpArrow, in: window, modifiers: .option), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(calls, ["escape", "down", "up"])

        textView.unmarkText()
        XCTAssertFalse(textView.hasMarkedText())
        XCTAssertEqual(window.routeKeyDown(try key(.DownArrow, in: window), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(window.routeKeyDown(try key(.Return, in: window), isKeyWindow: { true }), .invoked)
        XCTAssertEqual(calls, ["escape", "down", "up", "down", "return"])
    }

    func testControlCommandPressStartsTheSystemDragOnlyWhenEnabled() throws {
        let saved = Window.dragsOnControlCommandGesture
        defer { Window.dragsOnControlCommandGesture = saved }
        let window = makeWindow()
        defer { window.close() }
        window.isMovable = true

        Window.dragsOnControlCommandGesture = { true }
        XCTAssertTrue(window.startsSystemWindowDrag(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command])))
        XCTAssertFalse(window.startsSystemWindowDrag(try mouse(.leftMouseDown, in: window, modifiers: .control)))
        XCTAssertFalse(window.startsSystemWindowDrag(try mouse(.leftMouseDown, in: window, modifiers: .command)))
        XCTAssertFalse(window.startsSystemWindowDrag(try mouse(.rightMouseDown, in: window, modifiers: [.control, .command])))

        window.isMovable = false
        XCTAssertFalse(window.startsSystemWindowDrag(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command])))

        window.isMovable = true
        Window.dragsOnControlCommandGesture = { false }
        XCTAssertFalse(window.startsSystemWindowDrag(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command])))
    }

    func testControlPressStillReachesMouseHandlers() throws {
        let saved = Window.dragsOnControlCommandGesture
        defer { Window.dragsOnControlCommandGesture = saved }
        Window.dragsOnControlCommandGesture = { true }
        let window = makeWindow()
        defer { window.close() }
        let owner = NSObject()
        var presses: [NSEvent.ModifierFlags] = []
        window.set(mouseHandler: { event in
            presses.append(event.modifierFlags.intersection([.control, .command]))
            return .invoked
        }, with: owner, for: .leftMouseDown, priority: .supreme)

        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: .control))
        XCTAssertEqual(presses, [.control])
    }

    func testControlCommandGestureSkipsTheAppMouseHandlers() throws {
        let saved = Window.dragsOnControlCommandGesture
        defer { Window.dragsOnControlCommandGesture = saved }
        let window = makeWindow()
        defer { window.close() }
        let owner = NSObject()
        var seen: [NSEvent.EventType] = []
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            window.set(mouseHandler: { event in
                seen.append(event.type)
                return .invoked
            }, with: owner, for: type, priority: .supreme)
        }

        Window.dragsOnControlCommandGesture = { true }
        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseDragged, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseUp, in: window, modifiers: [.control, .command]))
        XCTAssertEqual(seen, [])

        Window.dragsOnControlCommandGesture = { false }
        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseUp, in: window, modifiers: [.control, .command]))
        XCTAssertEqual(seen, [.leftMouseDown, .leftMouseUp])
    }

    private func makeWindow() -> Window {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func makeWindowWithEditor() -> (Window, NSTextView) {
        let window = makeWindow()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 40))
        window.contentView?.addSubview(textView)
        XCTAssertTrue(window.makeFirstResponder(textView))
        return (window, textView)
    }

    private func key(_ key: KeyboardKey, in window: Window, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue))
    }

    private func mouse(_ type: NSEvent.EventType, in window: Window, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 60, y: 40), modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
}
