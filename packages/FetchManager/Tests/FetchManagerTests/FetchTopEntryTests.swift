import XCTest
@testable import FetchManager

final class FetchTopEntryTests: XCTestCase {
    func testPausedEntryIsNotPromotedWhenTheQueueIsIdle() {
        XCTAssertNil(fetchTopEntry(afterUpdating: "paused", priority: 1, isPaused: true, currentTop: nil))
    }

    func testPausedEntryDoesNotPreemptTheRunningDownload() {
        let top = fetchTopEntry(afterUpdating: "paused", priority: 1, isPaused: true, currentTop: ("running", 5))
        XCTAssertEqual(top?.0, "running")
        XCTAssertEqual(top?.1, 5)
    }

    func testPausingTheTopEntryClearsTop() {
        XCTAssertNil(fetchTopEntry(afterUpdating: "running", priority: 5, isPaused: true, currentTop: ("running", 5)))
    }

    func testActiveEntryBecomesTopWhenTheQueueIsIdle() {
        let top = fetchTopEntry(afterUpdating: "new", priority: 3, isPaused: false, currentTop: nil)
        XCTAssertEqual(top?.0, "new")
        XCTAssertEqual(top?.1, 3)
    }

    func testHigherPriorityEntryPreemptsTop() {
        XCTAssertEqual(fetchTopEntry(afterUpdating: "urgent", priority: 1, isPaused: false, currentTop: ("running", 5))?.0, "urgent")
    }

    func testTopLosingPriorityIsDemoted() {
        XCTAssertNil(fetchTopEntry(afterUpdating: "running", priority: 9, isPaused: false, currentTop: ("running", 5)))
    }

    func testLowerPriorityEntryLeavesTopAlone() {
        XCTAssertEqual(fetchTopEntry(afterUpdating: "later", priority: 9, isPaused: false, currentTop: ("running", 5))?.0, "running")
    }

    func testRemovedEntryClearsTopOnlyWhenItWasTop() {
        XCTAssertNil(fetchTopEntry(afterUpdating: "running", priority: Optional<Int>.none, isPaused: false, currentTop: ("running", 5)))
        XCTAssertEqual(fetchTopEntry(afterUpdating: "other", priority: Optional<Int>.none, isPaused: false, currentTop: ("running", 5))?.0, "running")
    }
}
