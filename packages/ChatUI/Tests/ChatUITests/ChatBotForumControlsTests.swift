import XCTest
@testable import ChatUI

final class ChatBotForumControlsTests: XCTestCase {
    func testInvitedBotUsesComposerWhileHistoryLoadsAndKeepsExplicitStartActions() {
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 0, threadId: nil, isBlocked: false, isInvitedBotChat: true))
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 0, threadId: nil, isBlocked: true, isInvitedBotChat: true))
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 0, threadId: nil, isBlocked: false, hasInteractiveStart: true, isInvitedBotChat: true))
    }

    func testStartMatchesIOSHistoryAndThreadRules() {
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: nil, threadId: nil, isBlocked: false))
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 0, threadId: nil, isBlocked: false))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 1, threadId: nil, isBlocked: false))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 0, threadId: 1, isBlocked: false))
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 1, threadId: 1, isBlocked: true))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: true, historyCount: 0, threadId: nil, isBlocked: true))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: false, isScheduled: false, historyCount: 0, threadId: nil, isBlocked: false))
    }

    func testInteractiveStartShowsStartEvenWithHistory() {
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: nil, threadId: nil, isBlocked: false, hasInteractiveStart: true))
        XCTAssertTrue(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 5, threadId: nil, isBlocked: false, hasInteractiveStart: true))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: false, historyCount: 5, threadId: 1, isBlocked: false, hasInteractiveStart: true))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: true, isScheduled: true, historyCount: 5, threadId: nil, isBlocked: false, hasInteractiveStart: true))
        XCTAssertFalse(ChatBotForumControls.showsStart(isBot: false, isScheduled: false, historyCount: 5, threadId: nil, isBlocked: false, hasInteractiveStart: true))
    }

    func testInteractiveStartNeverSendsStartAutomatically() {
        XCTAssertFalse(ChatBotForumControls.startsBotAutomatically(behavior: .interactive, historyCount: nil))
        XCTAssertFalse(ChatBotForumControls.startsBotAutomatically(behavior: .interactive, historyCount: 0))
        XCTAssertFalse(ChatBotForumControls.startsBotAutomatically(behavior: .interactive, historyCount: 5))
    }

    func testLinkStartKeepsExistingAutomaticRules() {
        XCTAssertTrue(ChatBotForumControls.startsBotAutomatically(behavior: .automatic, historyCount: nil))
        XCTAssertFalse(ChatBotForumControls.startsBotAutomatically(behavior: .none, historyCount: nil))
        XCTAssertFalse(ChatBotForumControls.startsBotAutomatically(behavior: .none, historyCount: 1))
        XCTAssertTrue(ChatBotForumControls.startsBotAutomatically(behavior: .none, historyCount: 2))
    }

    func testForumNavbarMatchesIOSHistoryAndThreadRules() {
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: false, isPinned: false, historyCount: nil, threadId: nil), .hidden)
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: false, isPinned: false, historyCount: 0, threadId: nil), .hidden)
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: false, isPinned: false, historyCount: 1, threadId: nil), .search)
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: false, isPinned: false, historyCount: 0, threadId: 1), .more)
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: true, isPinned: false, historyCount: 1, threadId: 1), .hidden)
        XCTAssertEqual(ChatBotForumControls.navigationAction(hasForum: true, isPreview: false, isPinned: true, historyCount: 1, threadId: 1), .hidden)
        XCTAssertNil(ChatBotForumControls.navigationAction(hasForum: false, isPreview: false, isPinned: false, historyCount: 1, threadId: nil))
    }
}
