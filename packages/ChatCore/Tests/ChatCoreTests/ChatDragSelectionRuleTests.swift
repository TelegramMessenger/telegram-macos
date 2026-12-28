import Postbox
import TelegramCore
import XCTest
@testable import ChatCore

final class ChatDragSelectionRuleTests: XCTestCase {
    private func message(_ media: [Media]) -> Message {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(1))
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [],
                       localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: media, peers: SimpleDictionary(),
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil,
                       associatedStories: [:])
    }

    func testDragPassesServiceLines() {
        let pinned = message([TelegramMediaAction(action: .pinnedMessageUpdated)])
        XCTAssertFalse(chatHistoryDragTakes(pinned, selecting: true))
        XCTAssertTrue(chatHistoryDragTakes(pinned, selecting: false))
    }

    func testDragTakesMessagesAndCalls() {
        XCTAssertTrue(chatHistoryDragTakes(message([]), selecting: true))
        let call = TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: nil, duration: nil, isVideo: false))
        XCTAssertTrue(chatHistoryDragTakes(message([call]), selecting: true))
    }
}
