import XCTest
@testable import CallRules

final class CallRemovalTests: XCTestCase {
    func testRemovingACallClearsOnlyItsOwnSlot() {
        final class Session {}
        let current = Session(), stale = Session()
        XCTAssertNil(callSlot(current, removing: current))
        XCTAssertTrue(callSlot(current, removing: stale) === current)
        XCTAssertNil(callSlot(nil, removing: stale))
    }

    func testGroupCallClosingLateKeepsTheNextGroupCallsSlot() {
        final class GroupCall {}
        let leaving = GroupCall(), joined = GroupCall()
        XCTAssertTrue(callSlot(joined, removing: leaving) === joined)
        XCTAssertNil(callSlot(leaving, removing: leaving))
    }
}
