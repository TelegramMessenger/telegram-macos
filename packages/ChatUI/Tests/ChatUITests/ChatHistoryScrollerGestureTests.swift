import AppKit
import LoomCompiler
import LoomUI
import XCTest
@testable import ChatUI

final class ChatHistoryScrollerGestureTests: XCTestCase {
    func testOnlyAScrollableVisibleIndicatorOwnsTheScrollbarRail() {
        let frame = CGRect(x: 40, y: 20, width: 300, height: 400)
        let gutter = CGPoint(x: 328, y: 200)
        XCTAssertTrue(ChatHistoryScrollerGesture.contains(gutter, frame: frame, contentHeight: 800, showsIndicator: true))
        XCTAssertFalse(ChatHistoryScrollerGesture.contains(CGPoint(x: 327, y: 200), frame: frame, contentHeight: 800, showsIndicator: true))
        XCTAssertFalse(ChatHistoryScrollerGesture.contains(CGPoint(x: 328, y: 19), frame: frame, contentHeight: 800, showsIndicator: true))
        XCTAssertFalse(ChatHistoryScrollerGesture.contains(gutter, frame: frame, contentHeight: 401, showsIndicator: true))
        XCTAssertFalse(ChatHistoryScrollerGesture.contains(gutter, frame: frame, contentHeight: 800, showsIndicator: false))
    }

    func testScrollbarKeepsTheGestureWhenThePointerLeavesTheRail() throws {
        let (view, window) = try makeHistory()
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        let gesture = ChatHistoryScrollerGesture()
        let startOffset = scroll.scrollOffset.y
        var beginCount = 0
        let down = try event(.leftMouseDown, point: CGPoint(x: 198, y: 190), in: view)
        XCTAssertTrue(gesture.handle(down, scroller: view) { beginCount += 1 })
        XCTAssertEqual(beginCount, 1)

        let drag = try event(.leftMouseDragged, point: CGPoint(x: 130, y: 120), in: view)
        XCTAssertTrue(gesture.handle(drag, scroller: nil) { XCTFail("A drag cannot start another gesture") })
        XCTAssertLessThan(scroll.scrollOffset.y, startOffset)

        let up = try event(.leftMouseUp, point: CGPoint(x: 130, y: 120), in: view)
        XCTAssertTrue(gesture.handle(up, scroller: nil) { XCTFail("A release cannot start another gesture") })
        XCTAssertFalse(gesture.handle(drag, scroller: view) { XCTFail("Mouse-up must release the scrollbar") })
    }

    func testSelectionStartingInChatContentStaysInChatWhenItReachesTheRail() throws {
        let (view, window) = try makeHistory()
        defer { window.close() }
        let gesture = ChatHistoryScrollerGesture()
        let down = try event(.leftMouseDown, point: CGPoint(x: 130, y: 120), in: view)
        let drag = try event(.leftMouseDragged, point: CGPoint(x: 198, y: 190), in: view)
        let up = try event(.leftMouseUp, point: CGPoint(x: 198, y: 190), in: view)

        XCTAssertFalse(gesture.handle(down, scroller: nil) { XCTFail("Content must keep the gesture") })
        XCTAssertFalse(gesture.handle(drag, scroller: view) { XCTFail("Moving into the rail cannot claim a gesture") })
        XCTAssertFalse(gesture.handle(up, scroller: view) { XCTFail("The content press owns its release") })
    }

    private func makeHistory() throws -> (LoomView, NSWindow) {
        _ = NSApplication.shared
        let document = try LoomCompiler.compile("""
        ScrollView(anchor: .bottom) {
            Text("History").frame(height: 1000)
        }
        """)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomView(document: document, frame: frame)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func event(_ type: NSEvent.EventType, point: CGPoint, in view: LoomView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                                        timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                        eventNumber: 0, clickCount: 1, pressure: 0))
    }
}
