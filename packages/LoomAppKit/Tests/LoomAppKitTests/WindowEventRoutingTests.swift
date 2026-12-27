import AppKit
import LoomUI
import Strings
import XCTest
@testable import LoomAppKit

final class WindowEventRoutingTests: XCTestCase {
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
        let window = makeTitledWindow()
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

    func testOverlayCleanupPreservesUnderlyingKeyAndMouseHandlers() throws {
        let window = makeTitledWindow()
        defer { window.close() }
        let screen = NSObject()
        let modal = NSObject()
        var calls: [String] = []
        func register(_ owner: NSObject, _ name: String, _ priority: HandlerPriority) {
            window.set(escape: { _ in
                calls.append(name + " key")
                return .invoked
            }, with: owner, priority: priority)
            window.set(mouseHandler: { _ in
                calls.append(name + " mouse")
                return .invoked
            }, with: owner, for: .mouseDown, priority: priority)
        }
        func dispatch() throws {
            _ = window.routeKeyDown(try key(.Escape, in: window), isKeyWindow: { true })
            window.sendEvent(try mouse(.leftMouseDown, in: window))
        }
        defer { window.removeAllHandlers(for: screen) }
        register(screen, "screen", .low)
        register(modal, "modal", .modal)
        try dispatch()
        window.removeAllHandlers(for: modal)
        try dispatch()
        autoreleasepool {
            register(NSObject(), "expired", .supreme)
        }
        try dispatch()
        XCTAssertEqual(calls, ["modal key", "modal mouse", "screen key", "screen mouse", "screen key", "screen mouse"])
    }

    func testControlPressStillReachesMouseHandlers() throws {
        let saved = Window.dragsOnControlCommandGesture
        defer { Window.dragsOnControlCommandGesture = saved }
        Window.dragsOnControlCommandGesture = { true }
        let window = makeTitledWindow()
        defer { window.close() }
        let owner = NSObject()
        var presses: [PlatformModifierFlags] = []
        window.set(mouseHandler: { event in
            presses.append(event.modifiers.intersection([.control, .command]))
            return .invoked
        }, with: owner, for: .mouseDown, priority: .supreme)

        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: .control))
        XCTAssertEqual(presses, [.control])
    }

    func testControlCommandGestureSkipsTheAppMouseHandlers() throws {
        let saved = Window.dragsOnControlCommandGesture
        defer { Window.dragsOnControlCommandGesture = saved }
        let window = makeTitledWindow()
        defer { window.close() }
        let owner = NSObject()
        var seen: [PlatformEventKind] = []
        observePointer(in: window, with: owner) { seen.append($0) }

        Window.dragsOnControlCommandGesture = { true }
        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseDragged, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseUp, in: window, modifiers: [.control, .command]))
        XCTAssertEqual(seen, [])

        Window.dragsOnControlCommandGesture = { false }
        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: [.control, .command]))
        window.sendEvent(try mouse(.leftMouseUp, in: window, modifiers: [.control, .command]))
        XCTAssertEqual(seen, [.mouseDown, .mouseUp])
    }

    func testDraggingOverMixedDirectionSearchTextSelectsIt() throws {
        let firstMouse = try XCTUnwrap(class_getInstanceMethod(NSTextView.self, #selector(NSView.acceptsFirstMouse(for:))))
        let accepts: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        let original = method_setImplementation(firstMouse, imp_implementationWithBlock(accepts))
        defer { method_setImplementation(firstMouse, original) }
        let image = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        for (text, focused) in [("plain latin 2026", true), ("hi و 2026", true), ("hi و 2026", false)] {
            let window = makeTitledWindow()
            defer { window.close() }
            let field = LoomSearchField(frame: CGRect(x: 0, y: 0, width: 200, height: 30), style: .init(background: .white, searchImage: image, clearImage: image, placeholder: "", textColor: .black, placeholderColor: .black))
            window.contentView?.addSubview(field.slot.view)
            field.change(state: .focus, animated: false)
            field.setString(text)
            let input = field.textInput
            window.orderFront(nil)
            for (start, end) in [(0, 20), (20, 40), (40, 0), (60, 20)] {
                window.makeFirstResponder(focused ? input : nil)
                input.setSelectedRange(NSRange(location: 0, length: 0))
                let events = try [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)].map { try mouse($0, in: window, point: input.convert(NSPoint(x: $1, y: 8), to: nil)) }
                events.dropFirst().forEach { NSApp.postEvent($0, atStart: false) }
                window.sendEvent(events[0])
                while let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02), inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
                XCTAssertGreaterThan(input.selectedRange().length, 0, "\(text) focused \(focused) from \(start) to \(end)")
            }
        }
    }

    func testComposedHeaderClaimsOnlyItsUnoccupiedDragRegion() throws {
        _ = NSApplication.shared
        let header = ComposedHeaderSurface(frame: NSRect(x: 20, y: 20, width: 100, height: 60))
        let child = NSButton(frame: NSRect(x: 18, y: 12, width: 10, height: 14))
        header.addSubview(child)
        let window = DragWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isMovable = true
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let background = NSView(frame: content.bounds)
        content.addSubview(background)
        content.addSubview(header)
        let button = NSButton(frame: NSRect(x: 70, y: 20, width: 45, height: 30))
        content.addSubview(button)

        let emptyHeader = NSPoint(x: 60, y: 40)
        let buttonPoint = NSPoint(x: 90, y: 40)
        XCTAssertTrue(content.hitTest(emptyHeader) === background)
        XCTAssertTrue(content.hitTest(buttonPoint) === button)

        let owner = NSObject()
        var contentEvents: [PlatformEventKind] = []
        observePointer(in: window, with: owner) { contentEvents.append($0) }

        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            window.sendEvent(try mouse(type, in: window, point: emptyHeader))
        }
        XCTAssertEqual(window.dragStarts, [emptyHeader])
        XCTAssertTrue(contentEvents.isEmpty)

        window.sendEvent(try mouse(.leftMouseDown, in: window, point: buttonPoint))
        window.sendEvent(try mouse(.leftMouseDown, in: window, modifiers: .control, point: emptyHeader))
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: NSPoint(x: 60, y: 10)))
        defer { UserDefaults.settings.removeObject(forKey: "AppleActionOnDoubleClick") }
        for action in ["None", "Maximize"] {
            UserDefaults.settings.set(action, forKey: "AppleActionOnDoubleClick")
            window.sendEvent(try mouse(.leftMouseDown, in: window, point: emptyHeader, clickCount: 2))
        }
        XCTAssertEqual(window.zooms, 1)
        window.isMovable = false
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: emptyHeader))
        XCTAssertEqual(window.dragStarts, [emptyHeader])
        XCTAssertEqual(contentEvents, Array(repeating: .mouseDown, count: 4))

        window.isMovable = true
        header.setFrameSize(NSSize(width: 35, height: 60))
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: emptyHeader))
        let resizedHeader = NSPoint(x: 35, y: 40)
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: resizedHeader))
        header.isHidden = true
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: resizedHeader))

        XCTAssertEqual(window.dragStarts, [emptyHeader, resizedHeader])
        XCTAssertEqual(contentEvents, Array(repeating: .mouseDown, count: 6))
        header.isHidden = false
        let childPoint = NSPoint(x: 42, y: 40)
        XCTAssertTrue(content.hitTest(childPoint) === child)
        window.sendEvent(try mouse(.leftMouseDown, in: window, point: childPoint))
        XCTAssertEqual(window.dragStarts, [emptyHeader, resizedHeader])
        XCTAssertEqual(contentEvents, Array(repeating: .mouseDown, count: 7))
    }

    private final class ComposedHeaderSurface: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let hit = super.hitTest(point), hit !== self { return hit }
            guard let superview, let window = window as? Window else { return nil }
            let local = convert(point, from: superview)
            return window.claimWindowDragHit(for: self, atLocal: local, within: bounds) ? self : nil
        }
    }

    private final class DragWindow: Window {
        private(set) var dragStarts: [NSPoint] = [], zooms = 0

        override func performDrag(with event: NSEvent) { dragStarts.append(event.locationInWindow) }
        override func performZoom(_ sender: Any?) { zooms += 1 }
    }

    private func observePointer(in window: Window, with owner: NSObject, _ record: @escaping (PlatformEventKind) -> Void) {
        for type in [PlatformEventKind.mouseDown, .mouseDragged, .mouseUp] {
            window.set(mouseHandler: { record($0.kind); return .invoked }, with: owner, for: type, priority: .supreme)
        }
    }

    private func makeWindowWithEditor() -> (Window, NSTextView) {
        let window = makeTitledWindow()
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 160, height: 40))
        window.contentView?.addSubview(textView)
        XCTAssertTrue(window.makeFirstResponder(textView))
        return (window, textView)
    }

    private func mouse(_ type: NSEvent.EventType, in window: Window, modifiers: NSEvent.ModifierFlags = [], point: NSPoint = NSPoint(x: 60, y: 40), clickCount: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1))
    }
}

extension XCTestCase {
    func makeTitledWindow() -> Window {
        _ = NSApplication.shared
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    func key(_ key: KeyboardKey, in window: Window, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 1, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key.rawValue))
    }
}

final class KeyWindow: Window {
    override var isKeyWindow: Bool { true }
}
