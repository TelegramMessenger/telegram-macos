import HTMLBubblePolicy
import XCTest

final class TwidgetPrepareBudgetTests: XCTestCase {
    func testWaitsShareOneWindow() {
        let (window, perWindow) = (TwidgetPrepareBudget.window, TwidgetPrepareBudget.perWindow)
        defer { (TwidgetPrepareBudget.window, TwidgetPrepareBudget.perWindow) = (window, perWindow) }
        XCTAssertEqual(window, 0.25)
        XCTAssertEqual(perWindow, 0.06)

        TwidgetPrepareBudget.window = -1
        XCTAssertEqual(TwidgetPrepareBudget.take(1), 0.06)
        TwidgetPrepareBudget.window = .greatestFiniteMagnitude
        XCTAssertEqual(TwidgetPrepareBudget.take(0.01), 0.01)
        XCTAssertEqual(TwidgetPrepareBudget.take(-1), 0)
        TwidgetPrepareBudget.spent(0.05)
        XCTAssertEqual(TwidgetPrepareBudget.take(1), 0.01, accuracy: 1e-9)
        TwidgetPrepareBudget.spent(1)
        XCTAssertEqual(TwidgetPrepareBudget.take(1), 0)
        TwidgetPrepareBudget.window = -1
        XCTAssertEqual(TwidgetPrepareBudget.take(1), 0.06)
    }
}
