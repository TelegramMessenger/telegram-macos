import Foundation
import LoomCompiler
import LoomUI
import PlatformServices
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

    func testTheListHearsItsGestureOnceAlthoughAWindowHandlerPassesItOn() throws {
        let (view, window) = try makeHistory()
        defer { window.close() }
        let gesture = ChatHistoryScrollerGesture(), rail = CGPoint(x: 198, y: 190), content = CGPoint(x: 130, y: 120)
        let kinds: [PlatformEventKind] = [.mouseDown, .mouseDragged, .mouseUp]
        var heard: [CGPoint] = [], handled = 0
        view.onHostPrimaryPointer = { _, point in
            heard.append(point)
            return true
        }
        for kind in kinds {
            window.set(kind, with: self, priority: .supreme) { event in
                handled += 1
                guard handled <= kinds.count else { return .invoked }
                return gesture.handle(event, scroller: view, willBegin: {}) ? .invoked : .rejected
            }
        }
        defer { window.removeAllHandlers(for: self) }
        for (kind, point) in zip(kinds, [rail, content, content]) { window.mouse(kind, at: view.convert(point, to: nil)) }
        XCTAssertEqual(handled, 3, "the window got an event back that was meant for the list")
        XCTAssertEqual(heard, [rail, content, content])
    }

    func testSelectionStartingInChatContentStaysInChatWhenItReachesTheRail() throws {
        let (view, window) = try makeHistory()
        defer { window.close() }
        let gesture = ChatHistoryScrollerGesture()
        let down = try event(.mouseDown, point: CGPoint(x: 130, y: 120), in: view)
        let drag = try event(.mouseDragged, point: CGPoint(x: 198, y: 190), in: view)
        let up = try event(.mouseUp, point: CGPoint(x: 198, y: 190), in: view)

        XCTAssertFalse(gesture.handle(down, scroller: nil) { XCTFail("Content must keep the gesture") })
        XCTAssertFalse(gesture.handle(drag, scroller: view) { XCTFail("Moving into the rail cannot claim a gesture") })
        XCTAssertFalse(gesture.handle(up, scroller: view) { XCTFail("The content press owns its release") })
    }

    func makeHistory() throws -> (any LoomPageView, TestWindow) {
        UITestBootstrap.install()
        let document = try LoomCompiler.compile("""
        ScrollView(anchor: .bottom) {
            Text("History").frame(height: 1000)
        }
        """)
        let frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let view = LoomPlatformView.openPage(document: document, frame: frame)
        let window = UITestBootstrap.window(size: frame.size)
        window.mount(view)
        view.updateNow()
        return (view, window)
    }

    func event(_ kind: PlatformEventKind, point: CGPoint, in view: any LoomPageView) throws -> PlatformInputEvent {
        try XCTUnwrap(view.window as? TestWindow).mouseEvent(kind, at: view.convert(point, to: nil))
    }
}
