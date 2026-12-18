import XCTest
@testable import ChatUI

final class ChatUnreadReactionRefreshTests: XCTestCase {
    func testWaitsForVisibleMessagesAndReadingPermission() {
        var refresh = ChatUnreadReactionRefresh()
        refresh.update(threadId: nil, count: 1)
        XCTAssertFalse(refresh.consume(threadId: nil, canRead: true, hasCandidates: false, hasVisibleUnseen: false))
        XCTAssertFalse(refresh.consume(threadId: nil, canRead: false, hasCandidates: true, hasVisibleUnseen: false))
        XCTAssertTrue(refresh.consume(threadId: nil, canRead: true, hasCandidates: true, hasVisibleUnseen: false))
        refresh.update(threadId: nil, count: 1)
        XCTAssertFalse(refresh.pending)
    }

    func testTopicChangeAndReadBeforeRefresh() {
        var refresh = ChatUnreadReactionRefresh()
        refresh.update(threadId: 1, count: 1)
        XCTAssertFalse(refresh.consume(threadId: 2, canRead: true, hasCandidates: true, hasVisibleUnseen: false))
        XCTAssertFalse(refresh.consume(threadId: 1, canRead: true, hasCandidates: true, hasVisibleUnseen: true))
        XCTAssertFalse(refresh.pending)
        refresh.update(threadId: 2, count: 1)
        XCTAssertTrue(refresh.pending)
        refresh.update(threadId: 2, count: 0)
        XCTAssertFalse(refresh.pending)
    }
}
