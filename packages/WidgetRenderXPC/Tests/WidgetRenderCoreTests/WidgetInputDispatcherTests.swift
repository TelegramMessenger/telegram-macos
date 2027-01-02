import Foundation
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore
import XCTest

final class WidgetInputDispatcherTests: XCTestCase {
    private let first = StageTestHost("first")
    private let second = StageTestHost("second")
    private lazy var stage = StageTestStage(StageTestHost("root", [first, second]), target: first)
    private let dispatcher = WidgetInputDispatcher()

    private func send(_ kind: WidgetRemoteInput.Kind, modifiers: UInt = 0) -> Bool {
        dispatcher.dispatch(WidgetRemoteInput(kind: kind, x: 10, y: 20, modifiers: modifiers), on: stage)
    }

    private func kinds(_ host: StageTestHost) -> [PlatformEventKind] { host.delivered.map(\.kind) }

    func testPressPointerExitScrollAndReentrancy() throws {
        XCTAssertFalse(send(.move, modifiers: PlatformModifierFlags.command.rawValue | 1))
        XCTAssertEqual(first.delivered.last?.modifiers, .command)
        XCTAssertEqual(first.delivered.last?.locationInWindow, CGPoint(x: 110, y: 30))
        XCTAssertTrue(send(.down))
        stage.target = second
        XCTAssertFalse(send(.drag))
        XCTAssertTrue(send(.up))
        XCTAssertEqual(kinds(first), [.mouseMoved, .mouseDown, .mouseDragged, .mouseUp])
        XCTAssertFalse(send(.drag))
        XCTAssertEqual(kinds(second), [.mouseDragged])
        stage.target = nil
        XCTAssertTrue(send(.down))
        let leaf = StageTestHost("leaf")
        let top = StageTestHost("top", [StageTestHost("branch", [leaf]), first])
        XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .exit, x: 0, y: 0), on: StageTestStage(top)))
        XCTAssertEqual([top, leaf].map(kinds), [[.mouseExited], [.mouseExited]])
        stage.target = first
        XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .scroll, x: 0, y: 0, deltaX: .nan, deltaY: 0), on: stage))
        XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .scroll, x: 10, y: 20, deltaX: -2.5, deltaY: 40.25, precise: true, phase: 4, momentumPhase: .max), on: stage))
        let scroll = try XCTUnwrap(first.delivered.last?.scroll)
        XCTAssertEqual([scroll.deltaX, scroll.deltaY], [-2.5, 40.25])
        first.onDeliver = { [self] in
            first.onDeliver = nil
            stage.target = second
            _ = send(.up)
        }
        XCTAssertTrue(send(.down))
        XCTAssertEqual(kinds(first).suffix(2), [.mouseDown, .mouseUp])
        _ = send(.drag)
        XCTAssertEqual(kinds(second).suffix(1), [.mouseDragged])
    }
}
