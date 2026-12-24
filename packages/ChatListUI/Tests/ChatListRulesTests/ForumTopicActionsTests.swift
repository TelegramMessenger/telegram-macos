import XCTest
@testable import ChatListRules

final class ForumTopicActionsTests: XCTestCase {
    func testForumTopicActionPermissions() {
        let cases: [(Int64, Bool, Bool, Bool, Bool, Bool)] = [
            (1, true, true, true, false, false), (42, true, false, false, true, false),
            (42, false, true, false, true, false), (42, false, false, true, false, true), (42, false, false, false, false, false),
        ]
        for (threadId, owned, manages, deletes, canClose, canDelete) in cases {
            let p = ForumTopicActionPermissions(threadId: threadId, ownedByMe: owned, managesTopics: manages, deletesMessages: deletes)
            XCTAssertEqual(p.canClose, canClose); XCTAssertEqual(p.canDelete, canDelete)
        }
    }
}
