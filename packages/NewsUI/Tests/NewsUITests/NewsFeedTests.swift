import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedTests: XCTestCase {
    func testOnlyAnEmptySuccessfulRefreshAsksForOneMoreBatch() {
        for mask in 0..<64 {
            let requestsBatch = newsForYouLoadsAfterRefresh(wasRefreshing: mask & 1 != 0, isRefreshing: mask & 2 != 0,
                isLoadingMore: mask & 4 != 0, hasPosts: mask & 8 != 0, hasError: mask & 16 != 0, isExhausted: mask & 32 != 0)
            XCTAssertEqual(requestsBatch, mask == 1, "Refresh state flags \(mask)")
        }
    }

    func testOpeningByTimeAwayAndReturningFromAnotherScreen() {
        for (last, expected) in [(Optional(10000.0), NewsForYouOpening.keep), (9401, .keep), (9400, .offer), (6401, .offer),
                                 (6400, .replace), (10001, .replace), (nil, .replace)] {
            XCTAssertEqual(NewsForYouOpening.action(lastShown: last, now: 10000, returning: false), expected)
            XCTAssertEqual(NewsForYouOpening.action(lastShown: last, now: 10000, returning: true), expected == .replace ? .offer : expected)
        }
    }
}
