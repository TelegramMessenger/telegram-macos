import LoomUI
import PlatformServices
import XCTest
@testable import ChatUI

// Off the Mac the scroll bar belongs to LoomDesktop's surface, which these tests do not have.
extension ChatHistoryScrollerGestureTests {
    func testScrollbarKeepsTheGestureWhenThePointerLeavesTheRail() throws {
        let (view, window) = try makeHistory()
        defer { window.close() }
        let scroll = try XCTUnwrap(view.firstScroll())
        let gesture = ChatHistoryScrollerGesture()
        let startOffset = scroll.scrollOffset.y
        var beginCount = 0
        let down = try event(.mouseDown, point: CGPoint(x: 198, y: 190), in: view)
        XCTAssertTrue(gesture.handle(down, scroller: view) { beginCount += 1 })
        XCTAssertEqual(beginCount, 1)

        let drag = try event(.mouseDragged, point: CGPoint(x: 130, y: 120), in: view)
        XCTAssertTrue(gesture.handle(drag, scroller: nil) { XCTFail("A drag cannot start another gesture") })
        XCTAssertLessThan(scroll.scrollOffset.y, startOffset)

        let up = try event(.mouseUp, point: CGPoint(x: 130, y: 120), in: view)
        XCTAssertTrue(gesture.handle(up, scroller: nil) { XCTFail("A release cannot start another gesture") })
        XCTAssertFalse(gesture.handle(drag, scroller: view) { XCTFail("Mouse-up must release the scrollbar") })
    }
}
