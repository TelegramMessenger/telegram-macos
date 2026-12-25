import XCTest
@testable import GroupCallScreenUI

final class GroupCallEntryTests: XCTestCase {
    func testWithoutACallThereIsNothingToLeave() {
        XCTAssertEqual(GroupCallEntry(current: Int?.none, agreedToLeave: nil), .join)
        XCTAssertEqual(GroupCallEntry(current: nil, agreedToLeave: 1), .join)
    }

    func testACallIsNeverLeftWithoutAQuestion() {
        XCTAssertEqual(GroupCallEntry(current: 1, agreedToLeave: nil), .askToLeaveCurrentCall)
    }

    func testTheSameQuestionIsAskedOnce() {
        XCTAssertEqual(GroupCallEntry(current: 1, agreedToLeave: 1), .leaveCurrentCall)
    }

    func testACallThatBeganDuringTheQuestionIsNotTheOneThatWasAgreedOn() {
        XCTAssertEqual(GroupCallEntry(current: 2, agreedToLeave: 1), .askToLeaveCurrentCall)
    }
}
