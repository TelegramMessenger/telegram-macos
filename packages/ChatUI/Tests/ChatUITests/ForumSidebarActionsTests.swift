import XCTest
@testable import ChatUI

final class ForumSidebarActionsTests: XCTestCase {
    func testForumOwnerMenuContainsEveryRequestedActionInOrder() {
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .forum, canCreateTopics: true, canInviteMembers: true), [.mute, .newTopic, .addMembers])
    }

    func testRestrictedForumMenuKeepsAllowedActions() {
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .forum, canCreateTopics: false, canInviteMembers: false), [.mute])
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .forum, canCreateTopics: true, canInviteMembers: false), [.mute, .newTopic])
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .forum, canCreateTopics: false, canInviteMembers: true), [.mute, .addMembers])
    }

    func testSavedAndChannelMessagesUseTheirOwnMenus() {
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .savedMessages, canCreateTopics: true, canInviteMembers: true), [])
        XCTAssertEqual(ForumSidebarMenuPolicy.actions(kind: .channelMessages, canCreateTopics: true, canInviteMembers: true), [.mute, .markAllRead])
    }
}
