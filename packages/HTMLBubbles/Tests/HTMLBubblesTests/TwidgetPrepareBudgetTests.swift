import XCTest
@testable import HTMLBubbles

final class TwidgetPrepareBudgetTests: XCTestCase {
    func testTheBudgetRunsOutAndReturnsWithTheNextWindow() {
        let (window, perWindow) = (TwidgetPrepareBudget.window, TwidgetPrepareBudget.perWindow)
        defer { (TwidgetPrepareBudget.window, TwidgetPrepareBudget.perWindow) = (window, perWindow) }
        TwidgetPrepareBudget.perWindow = 0.5
        TwidgetPrepareBudget.window = -1
        XCTAssertEqual(TwidgetPrepareBudget.take(2), 0.5)
        TwidgetPrepareBudget.window = 3600
        TwidgetPrepareBudget.spent(0.25)
        XCTAssertEqual(TwidgetPrepareBudget.take(2), 0.25)
        XCTAssertEqual(TwidgetPrepareBudget.take(0.125), 0.125)
        TwidgetPrepareBudget.spent(1)
        XCTAssertEqual(TwidgetPrepareBudget.take(2), 0)
        TwidgetPrepareBudget.window = 0
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(TwidgetPrepareBudget.take(2), 0.5)
    }
}
