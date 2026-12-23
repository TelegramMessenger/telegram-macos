import FoundationUtils
import XCTest

final class CollectionHelpersTests: XCTestCase {
    private final class Counter { var equalities = 0 }

    private struct Key: Hashable {
        let value: Int
        let counter: Counter

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.counter.equalities += 1
            return lhs.value == rhs.value
        }

        func hash(into hasher: inout Hasher) { hasher.combine(value) }
    }

    func testUniqueElementsKeepFirstOccurrenceOrder() {
        XCTAssertEqual(sequence(first: 7) { $0 == 0 ? nil : $0 - 1 }.map { $0 % 3 }.uniqueElements, [1, 0, 2])
        XCTAssertEqual([3, 1, 3, 2, 1, 0].lazy.uniqueElements, [3, 1, 2, 0])
        XCTAssertTrue([Int]().uniqueElements.isEmpty)
    }

    func testUniqueElementsDoNotScanTheGrowingResult() {
        let counter = Counter()
        let input = (0..<2_048).map { Key(value: $0, counter: counter) }
        XCTAssertEqual(input.uniqueElements.map(\.value), Array(0..<2_048))
        XCTAssertLessThan(counter.equalities, 1_000_000)
    }
}
