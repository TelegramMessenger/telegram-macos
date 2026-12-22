import XCTest
import HistoryPointer

final class HistoryPointerTests: XCTestCase {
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
