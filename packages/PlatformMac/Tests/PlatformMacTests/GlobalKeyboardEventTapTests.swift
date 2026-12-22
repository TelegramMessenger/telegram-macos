import XCTest
import AppKit
@testable import PlatformMac

final class GlobalKeyboardEventTapTests: XCTestCase {
    func testLocalEventsPreserveRepeatsAndMouseButtons() throws {
        let repeatKey = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: true, keyCode: 49))
        XCTAssertEqual(repeatKey.shortcutEvent, .keyDown(49, isRepeat: true))
        for (type, expected) in [(CGEventType.otherMouseDown, PlatformShortcutEvent.mouseDown(3)), (.otherMouseUp, .mouseUp(3))] {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: CGMouseButton(rawValue: 3)!))
            XCTAssertEqual(NSEvent(cgEvent: event)?.shortcutEvent, expected)
        }
    }

    func testStrayEventsAreHarmless() throws {
        let tap = GlobalKeyboardEventTap.shared
        let before = tap.subscriberCount
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        tap.handle(type: .keyDown, event: event)
        tap.handle(type: .tapDisabledByTimeout, event: event)
        tap.handle(type: .tapDisabledByUserInput, event: event)
        XCTAssertEqual(tap.subscriberCount, before)
    }

    func testSubscriptionsShareOneTapAndReleaseIt() throws {
        guard #available(macOS 10.15, *), CGPreflightListenEventAccess() else {
            throw XCTSkip("No input monitoring permission for an event tap")
        }
        let tap = GlobalKeyboardEventTap.shared
        let before = tap.subscriberCount
        let input = MacPlatform().input
        var received: [PlatformShortcutEvent] = []
        let first = try XCTUnwrap(input.monitorGlobalShortcuts { received.append($0) })
        var other: [PlatformShortcutEvent] = []
        var second = input.monitorGlobalShortcuts { other.append($0) }
        XCTAssertNotNil(second)
        XCTAssertEqual(tap.subscriberCount, before + 2)
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true))
        tap.handle(type: .keyDown, event: event)
        XCTAssertEqual(received, [.keyDown(49, isRepeat: false)])
        XCTAssertEqual(other, received)
        second = nil
        XCTAssertEqual(tap.subscriberCount, before + 1)
        tap.handle(type: .tapDisabledByTimeout, event: event)
        tap.handle(type: .tapDisabledByUserInput, event: event)
        XCTAssertEqual(received, [.keyDown(49, isRepeat: false), .interrupted, .interrupted])
        XCTAssertEqual(other, [.keyDown(49, isRepeat: false)])
        first.cancel()
        first.cancel()
        XCTAssertEqual(tap.subscriberCount, before)
    }
}
