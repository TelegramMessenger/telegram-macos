import FoundationUtils
import XCTest

final class PercentCounterTests: XCTestCase {
    func testExactSharesInMultipleChoicePolls() {
        XCTAssertEqual(countNicePercent(votes: [671_089, 671_089], total: 671_089), [100, 100])
        XCTAssertEqual(countNicePercent(votes: [671_121, 677_900], total: 677_900), [99, 100])
    }

    func testLargeCountsKeepTheirFullWidthRemainders() {
        XCTAssertEqual(countNicePercent(votes: [Int.max, Int.max], total: Int.max), [100, 100])
        XCTAssertEqual(countNicePercent(votes: [Int.max / 2, Int.max - Int.max / 2], total: Int.max), [50, 50])
    }

    func testSingleChoiceRemaindersAndTies() {
        XCTAssertEqual(countNicePercent(votes: [2, 1], total: 3), [67, 33])
        XCTAssertEqual(countNicePercent(votes: [1, 1, 1], total: 3), [33, 33, 33])
        XCTAssertEqual(countNicePercent(votes: [0, 0], total: 0), [0, 0])
    }

    func testOverflowingVoteSharesSaturateWithoutTrapping() {
        XCTAssertEqual(countNicePercent(votes: [Int.max], total: 99), [Int.max])
        XCTAssertEqual(countNicePercent(votes: [Int.max, Int.max], total: 99), [Int.max, Int.max])
        XCTAssertEqual(countNicePercent(votes: [Int.max], total: 100), [Int.max])
        XCTAssertEqual(countNicePercent(votes: [Int.min], total: 99), [Int.min])
        XCTAssertEqual(countNicePercent(votes: [Int.min], total: 100), [Int.min])
    }
}
