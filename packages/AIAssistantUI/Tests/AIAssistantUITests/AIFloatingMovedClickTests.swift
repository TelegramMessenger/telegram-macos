import AppKit
import XCTest
@testable import AIAssistantUI

final class AIFloatingMovedClickTests: XCTestCase {
    private let full = NSRect(x: 0, y: 0, width: 1512, height: 944)
    private let compact = NSRect(x: 982, y: 0, width: 514, height: 722)
    private let panel = NSRect(x: 1022, y: 40, width: 434, height: 638)
    private let switcher = NSPoint(x: 1380, y: 650)

    func testQuartzPointBecomesCocoaScreenPoint() {
        XCTAssertEqual(AIFloatingClickPolicy.screenPoint(quartz: CGPoint(x: 10, y: 20), primaryHeight: 900), NSPoint(x: 10, y: 880))
    }

    func testLocationMatchingTheCurrentFrameStays() {
        let stored = NSPoint(x: switcher.x - compact.minX, y: switcher.y - compact.minY)
        XCTAssertNil(AIFloatingClickPolicy.movedLocation(stored: stored, screen: switcher, frame: compact))
    }

    func testLocationMeasuredAgainstTheOldFrameMovesIntoTheNewOne() {
        let stored = NSPoint(x: switcher.x - full.minX, y: switcher.y - full.minY)
        XCTAssertEqual(AIFloatingClickPolicy.movedLocation(stored: stored, screen: switcher, frame: compact), NSPoint(x: 398, y: 650))
    }

    func testClickOnThePanelMeasuredAgainstTheOldFrameNoLongerClosesIt() {
        let stored = NSPoint(x: switcher.x - full.minX, y: switcher.y - full.minY)
        let stale = NSPoint(x: compact.minX + stored.x, y: compact.minY + stored.y)
        let staleContext = AIFloatingClickPolicy.Context(source: .overlay, point: stale, panel: panel)
        XCTAssertEqual(AIFloatingClickPolicy.decide(staleContext), .close(swallow: true))
        let moved = AIFloatingClickPolicy.movedLocation(stored: stored, screen: switcher, frame: compact) ?? stored
        let placed = NSPoint(x: compact.minX + moved.x, y: compact.minY + moved.y)
        let placedContext = AIFloatingClickPolicy.Context(source: .overlay, point: placed, panel: panel, hitsPanel: panel.contains(placed))
        XCTAssertEqual(AIFloatingClickPolicy.decide(placedContext), .pass)
    }

    func testEventMadeForTheCurrentFrameIsNotRebuilt() throws {
        let window = NSWindow(contentRect: NSRect(x: 300, y: 200, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 50, y: 60), modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 7, clickCount: 1, pressure: 1))
        XCTAssertTrue(AIFloatingAssistant.placed(event, in: window) === event)
        window.setFrame(NSRect(x: 100, y: 100, width: 600, height: 500), display: false)
        XCTAssertTrue(AIFloatingAssistant.placed(event, in: window) === event)
    }
}
