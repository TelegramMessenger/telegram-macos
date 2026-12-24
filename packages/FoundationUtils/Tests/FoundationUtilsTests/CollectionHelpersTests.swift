import FoundationUtils
import XCTest

final class CollectionHelpersTests: XCTestCase {
    func testUniqueElementsPreservesFirstOccurrenceOrder() {
        XCTAssertEqual(([Int]()).uniqueElements, [])
        XCTAssertEqual([42].uniqueElements, [42])
        XCTAssertEqual([1, 1, 1, 1].uniqueElements, [1])
        XCTAssertEqual([3, 1, 2, 1, 3, 4, 2].uniqueElements, [3, 1, 2, 4])
        XCTAssertEqual(["b", "a", "b", "c", "a"].uniqueElements, ["b", "a", "c"])
    }

    func testUniqueElementsWorksOnSinglePassSequence() {
        let sequence = AnySequence([5, 3, 5, 1, 3, 2])
        XCTAssertEqual(sequence.uniqueElements, [5, 3, 1, 2])
    }

    func testUniqueElementsHandlesLargeInputs() {
        let count = 20_000
        let input = Array(0 ..< count) + Array(0 ..< count)
        let result = input.uniqueElements
        XCTAssertEqual(result.count, count)
        XCTAssertEqual(result.first, 0)
        XCTAssertEqual(result.last, count - 1)
    }
}
