import AppKit
import Strings
@testable import LoomAppKit
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import StoriesUI

private final class TestKeyWindow: Window {
    override var isKeyWindow: Bool { true }
}

final class StoryViewerWiringTests: XCTestCase {
    private final class Owner: NSObject {}

    override func setUp() {
        super.setUp()
        StoriesTestTheme.installWithApplication()
    }

    private func makeWindow() -> TestKeyWindow {
        let window = TestKeyWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func send(_ key: KeyboardKey, to window: TestKeyWindow) throws {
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
            _ = window.routeKeyDown(event, isKeyWindow: { window.isKeyWindow })
        } else {
            window.sendEvent(event)
        }
    }

    func testExplicitEmptyModifiersWouldBlockModalAllHandlers() throws {
        let window = makeWindow()
        let owner = Owner()
        let overlayOwner = Owner()
        var overlayHit = false

        window.set(handler: { _ in .invoked }, with: owner, for: .DownArrow, priority: .modal, modifierFlags: [])
        window.set(handler: { _ in
            overlayHit = true
            return .invoked
        }, with: overlayOwner, for: .All, priority: .modal)

        try send(.DownArrow, to: window)
        XCTAssertFalse(overlayHit)

        window.removeAllHandlers(for: owner)
        window.removeAllHandlers(for: overlayOwner)
        window.close()
    }

    func testKeyBindingsTableUsesNilModifiersForArrowsAndDeleteAndRoutesUnderModalAllOverlay() throws {
        let unmodified: Set<KeyboardKey> = [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete]
        for binding in StoryViewerLoomLibrary.keyBindings where unmodified.contains(binding.key) {
            XCTAssertNil(binding.modifiers, "Key \(binding.name) must use nil modifiers so modal .All handlers run first")
        }
        let window = makeWindow()
        let owner = Owner()
        let overlayOwner = Owner()
        var viewerHits: [String] = []
        var overlayHits: [KeyboardKey] = []

        for binding in StoryViewerLoomLibrary.keyBindings {
            window.set(binding.key, binding.modifiers, with: owner, priority: .modal) { _ in
                viewerHits.append(binding.name)
                return .invoked
            }
        }
        window.set(handler: { event in
            if let key = event.keyPress.flatMap(KeyboardKey.init(rawValue:)) { overlayHits.append(key) }
            return .invoked
        }, with: overlayOwner, for: .All, priority: .modal)

        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }
        XCTAssertEqual(overlayHits, [.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete])
        XCTAssertEqual(viewerHits, [])

        window.removeAllHandlers(for: overlayOwner)
        for key in [KeyboardKey.LeftArrow, .RightArrow, .UpArrow, .DownArrow, .Delete] {
            try send(key, to: window)
        }
        XCTAssertEqual(viewerHits, ["left", "right", "up", "down", "delete"])

        window.removeAllHandlers(for: owner)
        window.close()
    }
}
