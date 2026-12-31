import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListPageRequestTests: XCTestCase {
    func testAPageIsRequestedOnlyWhereMoreChatsExist() {
        let items = (0 ..< 3).map { position in
            let peer = sampleUser(Int64(10 + position), name: "User")
            let message = ChatListSyntheticPreview.message(peer: peer, text: "Text", id: Int32(position + 1), timestamp: 100 + Int32(position))
            let index = EngineChatListIndex(pinningIndex: nil, messageIndex: EngineMessage.Index(id: message.id, timestamp: message.timestamp))
            return EngineChatList.Item(id: .chatList(peer.id), index: .chatList(index), messages: [EngineMessage(message)], readCounters: nil, isMuted: false, draft: nil, threadData: nil, renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        }
        let paged = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: true, hasLater: true, isLoading: false)
        let complete = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false)

        let bottom = nextChatListPageRequest(after: "last", last: "last", view: paged)
        XCTAssertEqual(bottom.index, items.first?.index)
        XCTAssertFalse(bottom.isTop)
        let top = nextChatListPageRequest(after: nil, last: "last", view: paged)
        XCTAssertEqual(top.index, items.last?.index)
        XCTAssertFalse(top.isTop)
        XCTAssertNil(nextChatListPageRequest(after: "last", last: "last", view: complete).index)
        let stale = nextChatListPageRequest(after: "old", last: "last", view: paged)
        XCTAssertNil(stale.index)
        XCTAssertTrue(stale.isTop)
        XCTAssertTrue(nextChatListPageRequest(after: nil, last: nil, view: complete).isTop)
    }
}
