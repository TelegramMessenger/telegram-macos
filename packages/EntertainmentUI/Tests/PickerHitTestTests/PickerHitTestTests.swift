import Foundation
import PickerHitTest
import XCTest

final class PickerHitTestTests: XCTestCase {
    func testAxisLockHoldsFromTheFirstMovementUntilTheGestureEnds() {
        var lock = PickerAxisLock()
        func swallows(_ dx: CGFloat, _ dy: CGFloat, starts: Bool = false, ends: Bool = false) -> Bool {
            lock.swallows(dx: dx, dy: dy, starts: starts, ends: ends)
        }
        XCTAssertFalse(swallows(0, 0, starts: true))
        XCTAssertEqual([swallows(20, 2), swallows(1, 20), swallows(0, 0, ends: true), swallows(0, 0)], [true, true, true, false])
        XCTAssertEqual([swallows(2, 20, starts: true), swallows(20, 1), swallows(0, 0, ends: true)], [false, false, false])
        XCTAssertEqual([swallows(20, 1, starts: true), swallows(1, 20, starts: true), swallows(5, 5, starts: true)], [true, false, false])
    }
}
