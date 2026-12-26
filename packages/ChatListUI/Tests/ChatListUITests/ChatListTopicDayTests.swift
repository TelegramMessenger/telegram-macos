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
}
