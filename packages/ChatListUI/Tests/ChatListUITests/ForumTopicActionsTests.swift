import XCTest
@testable import ChatListUI

final class ForumTopicActionsTests: XCTestCase {
    func testGeneralTopicHasNoCloseOrDeleteEvenForAnAdministrator() {
        let permissions = ForumTopicActionPermissions(threadId: 1, ownedByMe: true, managesTopics: true, deletesMessages: true)
        XCTAssertFalse(permissions.canClose)
        XCTAssertFalse(permissions.canDelete)
    }

    func testTopicOwnerCanCloseWithoutDeleteMessagesPermission() {
        let permissions = ForumTopicActionPermissions(threadId: 42, ownedByMe: true, managesTopics: false, deletesMessages: false)
        XCTAssertTrue(permissions.canClose)
        XCTAssertFalse(permissions.canDelete)
    }

    func testManageTopicsAndDeleteMessagesAreSeparatePermissions() {
        let manager = ForumTopicActionPermissions(threadId: 42, ownedByMe: false, managesTopics: true, deletesMessages: false)
        XCTAssertTrue(manager.canClose)
        XCTAssertFalse(manager.canDelete)
        let moderator = ForumTopicActionPermissions(threadId: 42, ownedByMe: false, managesTopics: false, deletesMessages: true)
        XCTAssertFalse(moderator.canClose)
        XCTAssertTrue(moderator.canDelete)
        let member = ForumTopicActionPermissions(threadId: 42, ownedByMe: false, managesTopics: false, deletesMessages: false)
        XCTAssertFalse(member.canClose)
        XCTAssertFalse(member.canDelete)
    }
    func testTopicSwipeOrderAndReverseStates() {
        XCTAssertEqual(ForumTopicSwipePolicy.actions(isMuted: false, isClosed: false, canClose: true, canDelete: true), [.mute, .delete, .close])
        XCTAssertEqual(ForumTopicSwipePolicy.actions(isMuted: true, isClosed: true, canClose: true, canDelete: true), [.unmute, .delete, .reopen])
    }

    func testTopicSwipeHidesUnavailableManagementActions() {
        XCTAssertEqual(ForumTopicSwipePolicy.actions(isMuted: false, isClosed: false, canClose: false, canDelete: false), [.mute])
        XCTAssertEqual(ForumTopicSwipePolicy.actions(isMuted: false, isClosed: false, canClose: true, canDelete: false), [.mute, .close])
        XCTAssertEqual(ForumTopicSwipePolicy.actions(isMuted: true, isClosed: true, canClose: false, canDelete: true), [.unmute, .delete])
    }

}
