import ChatModeTypes
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import ChatListUI

final class ChatListTopicDayTests: XCTestCase {
    private let context = SearchCaptionTestContext(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))

    private func field(_ name: String, of item: EngineChatList.Item, message: Message) -> Value? {
        let item = item.withUpdatedCommunitySummary(messages: [EngineMessage(message)], readCounters: item.readCounters)
        guard case let .record(fields)? = ChatListLoomRows.record(ChatListLoomBench.sampleEntry(item, index: 0, mix: ""), key: "row", groupId: .root, context: context, dates: ChatListLoomRows.DateCache()) else { return nil }
        return fields[name]
    }

    func testATopicShowsTheLocalDayOfItsLastMessage() throws {
        TestTheme.scaledOnce
        let midnight = Int32(Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000)).timeIntervalSince1970)
        for timestamp in [midnight - 1, midnight, 0, .max] {
            let item = try XCTUnwrap(ChatListLoomBench.sampleTopicItems(ChatListLoomBench.sampleUsers(1), base: timestamp).first)
            let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
            let expected = try [XCTUnwrap(day.year), XCTUnwrap(day.month), XCTUnwrap(day.day)].map(Value.int)
            XCTAssertEqual(field("topicYMD", of: item, message: item.messages[0]._asMessage().withUpdatedAuthor(nil)), .list(expected), "\(timestamp)")
        }
    }

    func testAForwardedMessageIsMarkedInAChatButNotInSavedMessages() throws {
        TestTheme.scaledOnce
        let item = try XCTUnwrap(ChatListLoomBench.sampleItems(ChatListLoomBench.sampleUsers(1), base: 1).first), message = item.messages[0]._asMessage().withUpdatedAuthor(nil)
        let cases: [(PeerId, MessageForwardInfo.Flags?, Bool)] = [(message.id.peerId, nil, false), (message.id.peerId, [], true), (message.id.peerId, .isImported, false), (context.peerId, [], false)]
        for (chat, flags, marked) in cases {
            let forward = flags.map { MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: 0, authorSignature: "Anna", psaType: nil, flags: $0) }
            XCTAssertEqual(field("forwarded", of: item, message: message.withUpdatedId(MessageId(peerId: chat, namespace: message.id.namespace, id: message.id.id)).withUpdatedForwardInfo(forward)), .bool(marked))
        }
    }

    func testAFailedMessageLooksFailedInAChatWithoutThatMark() throws {
        TestTheme.scaledOnce
        let users = ChatListLoomBench.sampleUsers(2), context = SearchCaptionTestContext(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
        let items = [ChatListLoomBench.sampleItems(users, base: 100)[0], ChatListLoomBench.sampleItems(users, base: 100, mix: "noPeer")[1], ChatListLoomBench.sampleTopicItems(users, base: 100)[0]]
        for (item, flags) in items.flatMap({ item in [MessageFlags.Failed, .Unsent, []].map { (item, $0) } }) {
            let messages = [MessageFlags(), flags].map { item.messages[0]._asMessage().withUpdatedAuthor(nil).withUpdatedFlags($0) }
            let chat = EngineChatList.Item(id: item.id, index: item.index, messages: messages.map { EngineMessage($0) }, readCounters: nil, isMuted: false, draft: nil, threadData: item.threadData, renderedPeer: item.renderedPeer, presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
            guard case let .record(fields)? = ChatListLoomRows.record(ChatListLoomBench.sampleEntry(chat, index: 0, mix: ""), key: "chat", groupId: .root, context: context, dates: ChatListLoomRows.DateCache()) else { return XCTFail("no row") }
            let found = ChatListRowItem(CGSize(width: 320, height: 70), context: context, stableId: .empty, mode: .chat, messages: messages, renderedPeer: item.renderedPeer)
            XCTAssertEqual([fields["failed"], .bool(found.isFailed)], Array(repeating: .bool(flags == .Failed), count: 2))
        }
    }
}
