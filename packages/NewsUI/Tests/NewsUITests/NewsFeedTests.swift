import XCTest
#if canImport(NewsUI)
@testable import NewsUI
#endif

final class NewsFeedTests: XCTestCase {
    func testAnEmptyFinishedRefreshAsksForOneBatch() {
        XCTAssertTrue(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: false))
    }

    func testOnlyTheEndOfARefreshAsks() {
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: false, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: false, isRefreshing: true, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: true, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: false))
    }

    func testARefreshThatSettledTheFeedAsksNothing() {
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: true, hasPosts: false, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: false, hasPosts: true, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: true, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: true))
    }

    func testTheFollowUpBatchNeverAsksAgain() {
        XCTAssertTrue(newsForYouLoadsAfterRefresh(wasRefreshing: true, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: false, isRefreshing: false, isLoadingMore: true, hasPosts: false, hasError: false, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: false, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: true, isExhausted: false))
        XCTAssertFalse(newsForYouLoadsAfterRefresh(wasRefreshing: false, isRefreshing: false, isLoadingMore: false, hasPosts: false, hasError: false, isExhausted: true))
    }
}
