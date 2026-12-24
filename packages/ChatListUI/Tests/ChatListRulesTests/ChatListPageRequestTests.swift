import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import ChatListRules

final class ChatListPageRequestTests: XCTestCase {
    private func sampleItems() -> [EngineChatList.Item] {
        (0 ..< 3).map { position in
            let peer = sampleUser(Int64(10 + position), name: "User")
            let message = ChatListSyntheticPreview.message(peer: peer, text: "Text", id: Int32(position + 1), timestamp: 100 + Int32(position))
            let index = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: message.id, timestamp: message.timestamp))
            return EngineChatList.Item(id: .chatList(peer.id), index: .chatList(index), messages: [EngineMessage(message)], readCounters: nil, isMuted: false, draft: nil, threadData: nil, renderedPeer: EngineRenderedPeer(peer: EnginePeer(peer)), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: true, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
        }
    }

    func testAPageIsRequestedOnlyWhereMoreChatsExist() {
        let items = sampleItems()
        let paged = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: true, hasLater: true, isLoading: false)
        let complete = EngineChatList(items: items, groupItems: [], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false)

        let bottom = nextChatListPageRequest(direction: .bottom, view: paged)
        XCTAssertEqual(bottom.index, items.first?.index)
        XCTAssertFalse(bottom.isTop)
        let top = nextChatListPageRequest(direction: .top, view: paged)
        XCTAssertEqual(top.index, items.last?.index)
        XCTAssertFalse(top.isTop)
        XCTAssertNil(nextChatListPageRequest(direction: .bottom, view: complete).index)
        XCTAssertTrue(nextChatListPageRequest(direction: .none, view: paged).isTop)
    }
}
