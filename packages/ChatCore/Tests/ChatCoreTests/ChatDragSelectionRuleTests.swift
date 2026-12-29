import TelegramCore
import XCTest
@testable import ChatCore

final class ChatDragSelectionRuleTests: XCTestCase {
    private let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(1))

    func testDragPassesServiceLines() {
        let pinned = chatTestMessage(1, in: peerId, media: [TelegramMediaAction(action: .pinnedMessageUpdated)])
        XCTAssertFalse(chatHistoryDragTakes(pinned, selecting: true))
        XCTAssertTrue(chatHistoryDragTakes(pinned, selecting: false))
    }

    func testDragTakesMessagesAndCalls() {
        XCTAssertTrue(chatHistoryDragTakes(chatTestMessage(1, in: peerId), selecting: true))
        let call = TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: nil, duration: nil, isVideo: false))
        XCTAssertTrue(chatHistoryDragTakes(chatTestMessage(1, in: peerId, media: [call]), selecting: true))
    }
}
