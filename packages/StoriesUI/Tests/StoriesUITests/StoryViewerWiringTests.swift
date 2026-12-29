import AppKit
import Strings
@testable import LoomAppKit
import XCTest
@testable import StoriesUI

private final class TestKeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

final class StoryViewerWiringTests: XCTestCase {
    private var window: TestKeyWindow!

    override func setUp() {
        super.setUp()
        StoriesTestTheme.installWithApplication()
        window = TestKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    override func tearDown() {
        window.removeAllHandlers(for: self)
        window.close()
        window = nil
        super.tearDown()
    }

    private func send(_ key: KeyboardKey) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: key.rawValue
        ))
        if event.window == nil {
            _ = window.routeKeyDown(event, isKeyWindow: { self.window.isKeyWindow })
        } else {
            window.sendEvent(event)
        }
    }

    private func overlayHits(for keys: [KeyboardKey]) throws -> [KeyboardKey?] {
        let overlay = NSObject()
        var hits: [KeyboardKey?] = []
        window.set(handler: { event in
            hits.append(event.keyPress.flatMap(KeyboardKey.init(rawValue:)))
            return .invoked
        }, with: overlay, for: .All, priority: .modal)
        defer { window.removeAllHandlers(for: overlay) }
        for key in keys {
            try send(key)
        }
        return hits
    }

    func testExplicitEmptyModifiersWouldBlockModalAllHandlers() throws {
        window.set(handler: { _ in .invoked }, with: self, for: .DownArrow, priority: .modal, modifierFlags: [])
        XCTAssertEqual(try overlayHits(for: [.DownArrow]), [])
    }

    func testKeyBindingsTableUsesNilModifiersForArrowsAndDeleteAndRoutesUnderModalAllOverlay() throws {
        let keys: [KeyboardKey] = [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete, .ForwardDelete]
        var viewerHits: [String] = []
        for binding in StoryViewerLoomLibrary.keyBindings {
            if keys.contains(binding.key) {
                XCTAssertNil(binding.modifiers, binding.name)
            }
            window.set(binding.key, binding.modifiers, with: self, priority: .modal) { _ in
                viewerHits.append(binding.name)
                return .invoked
            }
        }
        XCTAssertEqual(try overlayHits(for: keys), keys)
        XCTAssertEqual(viewerHits, [])
        for key in keys {
            try send(key)
        }
        XCTAssertEqual(viewerHits, ["left", "right", "up", "down", "delete", "delete"])
    }
}
