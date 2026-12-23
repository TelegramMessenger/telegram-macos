import FoundationUtils
import XCTest
final class PercentCounterTests: XCTestCase {
    func testLargeCountsStayExactWithoutOverflow() {
        XCTAssertEqual(countNicePercent(votes: [16_999_999, 100_000_000], total: 100_000_000), [16, 100])
        XCTAssertEqual(countNicePercent(votes: [Int.max, Int.max / 2], total: Int.max), [100, 49])
    }

    func testTiesAndOriginalOptionOrderArePreserved() {
        XCTAssertEqual(countNicePercent(votes: [1, 1, 1], total: 3), [33, 33, 33])
        XCTAssertEqual(countNicePercent(votes: [1, 2, 3], total: 6), [17, 33, 50])
        XCTAssertEqual(countNicePercent(votes: [0, 0], total: 0), [0, 0])
    }
}
