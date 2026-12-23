import AppKit
@testable import PlatformMac
import XCTest

final class MacWindowListingTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    func testEventMasksMatchAppKit() {
        let cases: [(PlatformEventKind, NSEvent.EventTypeMask)] = [
            (.mouseDown, .leftMouseDown), (.mouseUp, .leftMouseUp), (.mouseDragged, .leftMouseDragged), (.rightMouseDown, .rightMouseDown), (.rightMouseUp, .rightMouseUp),
            (.rightMouseDragged, .rightMouseDragged), (.otherMouseDown, .otherMouseDown), (.otherMouseUp, .otherMouseUp), (.otherMouseDragged, .otherMouseDragged),
            (.mouseMoved, .mouseMoved), (.mouseEntered, .mouseEntered), (.mouseExited, .mouseExited), (.keyDown, .keyDown), (.keyUp, .keyUp), (.modifiersChanged, .flagsChanged),
            (.scroll, .scrollWheel), (.magnify, .magnify), (.rotate, .rotate), (.swipe, .swipe), (.pressure, .pressure),
        ]
        for (kind, mask) in cases { XCTAssertEqual(kind.mask, UInt64(mask.rawValue), "\(kind)") }
        XCTAssertEqual(PlatformEventKind.other.mask, 0)
    }

    func testMovedAndReplayedEventsKeepTheirPress() throws {
        let window = makeWindow()
        defer { window.close() }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: .command, timestamp: 5, windowNumber: 0, context: nil, eventNumber: 9, clickCount: 2, pressure: 1))
        let moved = try XCTUnwrap(event.moved(to: CGPoint(x: 3, y: 4), in: window)?.nativeEvent)
        XCTAssertEqual(moved.type, .rightMouseDown)
        XCTAssertEqual(moved.locationInWindow, CGPoint(x: 3, y: 4))
        XCTAssertEqual(moved.timestamp, 5)
        XCTAssertEqual([moved.eventNumber, moved.clickCount, moved.windowNumber], [9, 2, window.windowNumber])
        XCTAssertEqual(moved.modifiers, .command)
        let release = try XCTUnwrap(event.replayed(as: .rightMouseUp, at: CGPoint(x: 5, y: 6), in: window)?.nativeEvent)
        XCTAssertEqual(release.type, .rightMouseUp)
        XCTAssertEqual(release.locationInWindow, CGPoint(x: 5, y: 6))
        XCTAssertEqual([release.eventNumber, release.clickCount, release.windowNumber], [9, 2, window.windowNumber])
        XCTAssertGreaterThan(release.timestamp, event.timestamp)
        XCTAssertNil(event.replayed(as: .other, at: .zero, in: window))
    }
}
