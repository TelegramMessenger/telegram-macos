import XCTest
import TelegramCore
@testable import StoriesUI

final class StoryStreamAdminTests: XCTestCase {
    private func message(isFromAdmin: Bool, paidStars: Int64?) -> GroupCallMessagesContext.Message {
        .init(id: .init(space: .remote, id: 1), stableId: 1, isIncoming: true, author: nil, isFromAdmin: isFromAdmin,
              text: "Hi", entities: [], date: 0, lifetime: 10, paidStars: paidStars)
    }

    func testEveryUnpaidAdminCommentIsShownAsAdmin() {
        let admin = message(isFromAdmin: true, paidStars: nil)
        XCTAssertTrue((0 ..< 100).allSatisfy { _ in StoryStreamRowFactory.isAdmin(admin) })
        XCTAssertFalse(StoryStreamRowFactory.isAdmin(message(isFromAdmin: true, paidStars: 10)))
        XCTAssertFalse(StoryStreamRowFactory.isAdmin(message(isFromAdmin: false, paidStars: nil)))
    }
}
