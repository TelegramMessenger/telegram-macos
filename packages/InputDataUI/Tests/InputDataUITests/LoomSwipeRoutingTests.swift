import XCTest
@testable import InputDataUI

final class LoomSwipeRoutingTests: XCTestCase {
    func testAPositiveDeltaXIsPreviousANegativeOneIsNext() {
        XCTAssertEqual(LoomScreenController.swipeDirection(deltaX: 1), -1)
        XCTAssertEqual(LoomScreenController.swipeDirection(deltaX: 0.25), -1)
        XCTAssertEqual(LoomScreenController.swipeDirection(deltaX: -1), 1)
        XCTAssertEqual(LoomScreenController.swipeDirection(deltaX: -0.25), 1)
    }

    func testASwipeWithoutAHorizontalDeltaGoesOn() {
        XCTAssertNil(LoomScreenController.swipeDirection(deltaX: 0))
        XCTAssertNil(LoomScreenController.swipeDirection(deltaX: -0.0))
        XCTAssertNil(LoomScreenController.swipeDirection(deltaX: .nan))
    }
}
