import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListTopicDayTests: XCTestCase {
    func testATopicShowsTheLocalDayOfItsLastMessage() throws {
        UITestBootstrap.install()
        let context = SearchCaptionTestContext(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let midnight = Int32(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000)).timeIntervalSince1970)
        for timestamp in [midnight - 1, midnight, 0, .max] {
            let item = try XCTUnwrap(ChatListLoomBench.sampleTopicItems(ChatListLoomBench.sampleUsers(1), base: timestamp).first)
            let message = item.messages[0]._asMessage().withUpdatedAuthor(nil)
            let topic = EngineChatList.Item(id: item.id, index: item.index, messages: [EngineMessage(message)], readCounters: item.readCounters, isMuted: false, draft: nil, threadData: item.threadData, renderedPeer: item.renderedPeer, presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
            let row = ChatListLoomRows.record(ChatListLoomBench.sampleEntry(topic, index: 0, mix: ""), key: "topic", groupId: .root, context: context, dates: ChatListLoomRows.DateCache())
            let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
            let expected = try [XCTUnwrap(day.year), XCTUnwrap(day.month), XCTUnwrap(day.day)].map(Value.int)
            guard case let .record(fields)? = row else { return XCTFail("no row") }
            XCTAssertEqual(fields["topicYMD"], .list(expected), "\(timestamp)")
        }
    }
}
