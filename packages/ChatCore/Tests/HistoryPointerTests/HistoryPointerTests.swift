import XCTest
import HistoryPointer
import PlatformServices

final class HistoryPointerTests: XCTestCase {
    private func click(_ modifiers: DesktopKeyModifiers = []) -> DesktopInputEvent {
        DesktopInputEvent(typeMask: DesktopInputEvent.mask(for: .mouseDown), kind: .mouseDown, modifiers: modifiers, location: .zero)
    }

    func testShiftAndProgrammaticTogglesKeepTheSelectionAnchor() {
        var selected: Set<Int> = []
        var anchor: Int?
        func toggle(_ id: Int, _ event: PlatformInputEvent?) {
            anchor = HistoryPointer.toggleSelection(id, in: &selected, anchor: anchor, event: event)
        }

        toggle(10, nil)
        XCTAssertNil(anchor)
        toggle(12, click(.shift))
        XCTAssertNil(anchor)
        toggle(7, click(.control))
        XCTAssertEqual(anchor, 7)
        toggle(15, click([.shift, .meta]))
        XCTAssertEqual(anchor, 7)
        toggle(12, nil)
        XCTAssertEqual(anchor, 7)
        toggle(15, click(.shift))
        XCTAssertEqual(anchor, 7)
        XCTAssertEqual(selected, [7, 10])
        toggle(20, click())
        XCTAssertEqual(anchor, 20)
        XCTAssertEqual(selected, [7, 10, 20])
    }

    func testDeselectingUsesTheNearestGreaterIDRegardlessOfSetOrder() {
        let ids: Set<Int> = [31, 4, 17, 40, 9, 25]
        for (id, next) in [(4, 9), (9, 17), (17, 25), (25, 31), (31, 40), (40, 40)] {
            var selected = ids
            let anchor = HistoryPointer.toggleSelection(id, in: &selected, anchor: 4, event: click())
            XCTAssertEqual(anchor, next)
            XCTAssertEqual(selected, ids.subtracting([id]))
        }
    }

    private func hit(_ x: CGFloat, y: CGFloat = 40, height: CGFloat = 400, visible: Bool = true,
                     frame: CGRect = CGRect(x: 20, y: 30, width: 100, height: 200)) -> Bool {
        HistoryPointer.contains(CGPoint(x: x, y: y), frame: frame, contentHeight: height, showsIndicator: visible)
    }

    func testVisibleRailNeedsMoreThanOnePointOfOverflow() {
        XCTAssertFalse(hit(107.9))
        XCTAssertTrue(hit(108, height: 201.1))
        XCTAssertTrue(hit(119.9))
        XCTAssertFalse(hit(120))
        XCTAssertFalse(hit(108, y: 29))
        XCTAssertFalse(hit(108, y: 230))
        XCTAssertTrue(hit(108, y: 30, frame: CGRect(x: 120, y: 230, width: -100, height: -200)))
        XCTAssertFalse(hit(108, height: 201))
        XCTAssertFalse(hit(108, visible: false))
    }

    func testOnlyDownHitTestsAndReleaseClearsCapture() {
        var captured: Int?
        var hits = 0
        func send(_ phase: HistoryPointer, x: CGFloat) -> Int? {
            phase.target(&captured) {
                hits += 1
                return hit(x) ? 7 : nil
            }
        }

        XCTAssertNil(send(.pressure, x: 110))
        XCTAssertNil(send(.drag, x: 110))
        XCTAssertEqual(send(.down, x: 110), 7)
        for phase in [HistoryPointer.pressure, .drag, .up] { XCTAssertEqual(send(phase, x: 0), 7) }
        XCTAssertNil(captured)
        XCTAssertNil(send(.up, x: 110))
        XCTAssertEqual(hits, 1)
        XCTAssertEqual(send(.down, x: 110), 7)
        XCTAssertNil(send(.down, x: 0))
        XCTAssertNil(send(.drag, x: 110))
    }
}
