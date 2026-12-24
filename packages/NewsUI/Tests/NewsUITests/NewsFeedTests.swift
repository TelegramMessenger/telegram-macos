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
}
