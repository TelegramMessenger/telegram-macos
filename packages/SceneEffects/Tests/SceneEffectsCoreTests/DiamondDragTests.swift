import XCTest
import SceneSimulation

final class DiamondDragTests: XCTestCase {
    func testTranslationIsRelativeToTheLastEventAndResetsBetweenDrags() {
        var input = DiamondTranslation()
        XCTAssertNil(input.delta(.zero, began: false, ended: true))
        XCTAssertEqual(input.delta(CGPoint(x: 2, y: 1), began: true, ended: false), CGPoint(x: 2, y: 1))
        XCTAssertEqual(input.delta(CGPoint(x: 6, y: -3), began: false, ended: true), CGPoint(x: 4, y: -4))
        XCTAssertFalse(input.cancel())
        XCTAssertEqual(input.delta(CGPoint(x: 15, y: 2), began: true, ended: false), CGPoint(x: 15, y: 2))
        XCTAssertTrue(input.cancel())
        XCTAssertNil(input.delta(.zero, began: false, ended: false))
        XCTAssertEqual(input.delta(CGPoint(x: 1, y: 1), began: true, ended: true), CGPoint(x: 1, y: 1))
    }

    func testTapRequiresShortTravelAndAnEnabledCenter() {
        func tap(_ x: CGFloat, _ time: Double, center: CGFloat? = 50) -> Float? {
            var drag = DiamondDrag(position: CGPoint(x: 50, y: 0), time: 0)
            return drag.move(to: CGPoint(x: x, y: 0), time: time, ending: true, center: center).tapDirection
        }
        XCTAssertEqual(tap(49, 0.1), -1)
        XCTAssertEqual(tap(50, 0.1), 1)
        XCTAssertNil(tap(60, 0.1))
        XCTAssertNil(tap(51, 0.25))
        XCTAssertNil(tap(51, 0.1, center: nil))
        XCTAssertNil(tap(51, -0.1))
    }

    func testVelocityUsesRecentSamplesAndBoundsZeroIntervals() {
        var drag = DiamondDrag(position: .zero, time: 0)
        let first = drag.move(to: CGPoint(x: 10, y: 2), time: 0, ending: false, center: 12)
        XCTAssertEqual(first.velocity.x, 2400, accuracy: 0.001)
        XCTAssertNil(first.tapDirection)
        _ = drag.move(to: CGPoint(x: 20, y: 4), time: 0.1, ending: false, center: nil)
        let last = drag.move(to: CGPoint(x: 16, y: 10), time: 0.12, ending: true, center: nil)
        XCTAssertEqual(last.velocity.x, -200, accuracy: 0.001)
        XCTAssertEqual(last.translation, CGPoint(x: -4, y: 6))
    }
}
