import XCTest
import TelegramCore
@testable import ChatHistoryModel

final class HashtagSearchHistoryTests: XCTestCase {
    func testHistorySortsByIndexAndPreservesReverseResultOrderForTies() {
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(48))
        func message(_ id: Int32, time: Int32, text: String) -> EngineRawMessage {
            return EngineRawMessage(stableId: UInt32(id), stableVersion: 0,
                           id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: time,
                           flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                           author: nil, text: text, attributes: [], media: [], peers: EngineSimpleDictionary(),
                           associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                           associatedThreadInfo: nil, associatedStories: [:])
        }
        let messages = [
            message(3, time: 8, text: "latest"),
            message(7, time: 5, text: "tie 1"),
            message(7, time: 5, text: "tie 2"),
            message(8, time: 2, text: "earliest"),
        ]
        let entries = hashtagSearchHistoryView(messages).entries
        XCTAssertEqual(entries.map { $0.message.text }, ["earliest", "tie 2", "tie 1", "latest"])
        XCTAssertTrue(entries.allSatisfy { !$0.isRead && $0.location == nil })

        let results = SearchMessagesResultState("tag", messages)
        XCTAssertEqual(results, SearchMessagesResultState("tag", messages.map { $0.withUpdatedText($0.text) }))
        XCTAssertNotEqual(results, SearchMessagesResultState("tag", Array(messages.reversed())))
        XCTAssertNotEqual(results, SearchMessagesResultState("tag", Array(messages.dropLast())))
        XCTAssertNotEqual(results, SearchMessagesResultState("other", messages))
    }
}
