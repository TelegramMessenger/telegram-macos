import Foundation
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore
import XCTest

final class WidgetInputDispatcherTests: XCTestCase {
    private let first = StageTestHost("first"), second = StageTestHost("second")
    private lazy var root = StageTestHost("root", [first, second])
    private lazy var stage = StageTestStage(root, target: first)
    private let dispatcher = WidgetInputDispatcher()

    private func send(_ kind: WidgetRemoteInput.Kind, clickCount: Int = 1, modifiers: UInt = 0) -> Bool {
        return dispatcher.dispatch(WidgetRemoteInput(kind: kind, x: 10, y: 20, clickCount: clickCount, modifiers: modifiers), on: stage)
    }

    private func kinds(_ host: StageTestHost) -> [PlatformEventKind] { host.delivered.map(\.kind) }

    func testAPressKeepsItsTargetUntilItEnds() {
        XCTAssertTrue(send(.down))
        stage.target = second
        XCTAssertFalse(send(.drag))
        XCTAssertTrue(send(.up))
        XCTAssertEqual(kinds(first), [.mouseDown, .mouseDragged, .mouseUp])
        XCTAssertEqual(kinds(second), [])
        XCTAssertTrue(send(.up))
        XCTAssertEqual(kinds(second), [.mouseUp])
    }

    func testMovesAndDragsWithoutAPressFollowThePointer() {
        XCTAssertFalse(send(.move))
        stage.target = second
        XCTAssertFalse(send(.drag))
        XCTAssertFalse(send(.move))
        XCTAssertEqual(kinds(first), [.mouseMoved])
        XCTAssertEqual(kinds(second), [.mouseDragged, .mouseMoved])
    }

    func testAPressOnNothingStillReportsTheState() {
        stage.target = nil
        XCTAssertTrue(send(.down))
        XCTAssertTrue(send(.up))
        XCTAssertEqual(kinds(root) + kinds(first) + kinds(second), [])
    }

    func testLeavingReachesEveryHostOnce() {
        let leaf = StageTestHost("leaf"), branch = StageTestHost("branch", [leaf]), top = StageTestHost("top", [branch, first])
        XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .exit, x: 0, y: 0), on: StageTestStage(top)))
        for host in [top, branch, leaf, first] {
            XCTAssertEqual(kinds(host), [.mouseExited], host.name)
        }
    }

    func testEventsCarryTheWindowPointAndBoundedClicks() {
        for (sent, expected) in [(-4, 0), (0, 0), (1, 1), (3, 3), (4, 3), (Int.max, 3)] {
            _ = send(.down, clickCount: sent)
            XCTAssertEqual(first.delivered.last?.clickCount, expected, "\(sent)")
        }
        XCTAssertEqual(first.delivered.last?.locationInWindow.x, 110)
        XCTAssertEqual(first.delivered.last?.locationInWindow.y, 30)
        XCTAssertEqual(stage.hits.last?.x, 110)
        XCTAssertEqual(stage.hits.last?.y, 30)
    }

    func testOnlyKeyboardModifiersPass() {
        _ = send(.move, modifiers: .max)
        XCTAssertEqual(first.delivered.last?.modifiers.rawValue, 0x1F << 16)
        _ = send(.move, modifiers: PlatformModifierFlags.command.rawValue | 1 << 23 | 1)
        XCTAssertEqual(first.delivered.last?.modifiers, .command)
    }

    func testAScrollKeepsItsDeltasAndBoundsItsPhases() throws {
        XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .scroll, x: 10, y: 20, deltaX: -2.5, deltaY: 40.25, precise: true, phase: 4, momentumPhase: .max), on: stage))
        let scroll = try XCTUnwrap(first.delivered.last?.scroll)
        XCTAssertEqual([scroll.deltaX, scroll.deltaY], [-2.5, 40.25])
        XCTAssertEqual([scroll.phase, scroll.momentumPhase], [4, 255])
        XCTAssertTrue(scroll.isPrecise)
        XCTAssertEqual(scroll.location.x, 110)
        XCTAssertEqual(scroll.location.y, 30)
    }

    func testAScrollWithoutFiniteDeltasIsDropped() {
        for (x, y) in [(Double.nan, 0), (0, .nan), (.infinity, 0), (0, -.infinity)] as [(Double, Double)] {
            XCTAssertFalse(dispatcher.dispatch(WidgetRemoteInput(kind: .scroll, x: 0, y: 0, deltaX: x, deltaY: y), on: stage))
        }
        XCTAssertEqual(kinds(first), [])
        XCTAssertEqual(stage.hits.count, 0)
    }

    func testInputDeliveredWhileAnotherIsHandledKeepsTheOrder() {
        first.onDeliver = { [self] in
            first.onDeliver = nil
            stage.target = second
            _ = send(.up)
        }
        XCTAssertTrue(send(.down))
        XCTAssertEqual(kinds(first), [.mouseDown, .mouseUp])
        _ = send(.drag)
        XCTAssertEqual(kinds(second), [.mouseDragged])
    }
}
