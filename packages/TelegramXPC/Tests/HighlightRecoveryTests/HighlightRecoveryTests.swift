import CodeHighlightCore
import XCTest

final class HighlightRecoveryTests: XCTestCase {
    func testLanguageWindowCountsOnlyDistinctCrashes() {
        var state = HighlightRecovery()
        for (key, time) in [("a", 0), ("b", 100), ("c", 600)] {
            state.crashed(key: key, language: "swift", now: Double(time))
        }
        XCTAssertFalse(state.contains(key: "other", language: "swift", now: 601))
        state.crashed(key: "d", language: "swift", now: 602)
        XCTAssertTrue(state.contains(key: "other", language: "swift", now: 901))
        XCTAssertFalse(state.contains(key: "other", language: "c", now: 901))
        XCTAssertFalse(state.contains(key: "other", language: "swift", now: 902))
    }

    func testBackoffCapSuccessAndInactivity() {
        var state = HighlightRecovery()
        for delay in [0.25, 0.5, 1, 2, 4, 8, 16, 30, 30] {
            state.recordTransient(key: "a", now: 10)
            XCTAssertTrue(state.contains(key: "a", language: "c", now: 10 + delay - 0.01))
            XCTAssertFalse(state.contains(key: "a", language: "c", now: 10 + delay))
        }
        state.recordTransient(key: "a", now: 310)
        XCTAssertFalse(state.contains(key: "a", language: "c", now: 310.25))
        state.succeeded(key: "a")
        XCTAssertFalse(state.contains(key: "a", language: "c", now: 310))
    }
}
