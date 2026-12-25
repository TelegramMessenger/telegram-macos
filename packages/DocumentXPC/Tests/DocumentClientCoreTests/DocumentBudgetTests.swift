import XCTest
@testable import DocumentClientCore

final class DocumentBudgetTests: XCTestCase {
    func testCountAndBytesAreLimitedAndReleased() {
        let budget = DocumentBudget(count: 2, bytes: 10)
        XCTAssertFalse(budget.reserve(11))
        XCTAssertTrue(budget.reserve(6))
        XCTAssertFalse(budget.reserve(5))
        XCTAssertTrue(budget.reserve(4))
        XCTAssertFalse(budget.reserve(0))
        XCTAssertEqual(budget.usage.count, 2)
        XCTAssertEqual(budget.usage.bytes, 10)
        budget.release(6)
        XCTAssertEqual(budget.usage.count, 1)
        XCTAssertEqual(budget.usage.bytes, 4)
        XCTAssertFalse(budget.reserve(.max))
        XCTAssertTrue(budget.reserve(6))
    }

    func testThreadsNeverPassTheLimits() {
        let budget = DocumentBudget(count: 3, bytes: 12)
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            for _ in 0 ..< 2_000 where budget.reserve(index) {
                let usage = budget.usage
                XCTAssertTrue((1 ... 3).contains(usage.count) && (index ... 12).contains(usage.bytes))
                budget.release(index)
            }
        }
        XCTAssertEqual(budget.usage.count, 0)
        XCTAssertEqual(budget.usage.bytes, 0)
    }

    func testOnlyTheLastAllowedWarmUpFailureClosesTheBudget() {
        let budget = DocumentLossBudget()
        let closing = DocumentBudget(count: .max, bytes: .max)
        for _ in 1 ..< DocumentLossBudget.maximumWarmupFailures { XCTAssertFalse(budget.recordFailure()) }
        XCTAssertTrue(budget.allowsWarmth)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in if budget.recordFailure() { _ = closing.reserve(0) } }
        XCTAssertFalse(budget.allowsWarmth)
        XCTAssertEqual(closing.usage.count, 1)
        XCTAssertEqual(budget.failureCount, DocumentLossBudget.maximumWarmupFailures + 7)
    }
}
