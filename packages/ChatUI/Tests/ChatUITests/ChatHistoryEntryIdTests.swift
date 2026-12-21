import Foundation
import XCTest
import Postbox
import TelegramCore
import ChatModeTypes
@testable import ChatPermissions

final class ChatHistoryEntryIdTests: XCTestCase {
    func testMediaIdEqualityAndSendingRightsIncludeGifs() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        func msg(_ stableId: UInt32, _ text: String) -> Message {
            makeChatTestMessage(stableId: stableId, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 100), timestamp: 1000, text: text)
        }
        let id1 = ChatHistoryEntryId.mediaId(0, msg(10, "hello")), id2 = ChatHistoryEntryId.mediaId(0, msg(10, "edited")), id3 = ChatHistoryEntryId.mediaId(0, msg(20, "hello")), other = ChatHistoryEntryId.mediaId(1, msg(10, "hello"))
        XCTAssertTrue(id1 == id2 && id1.hashValue == id2.hashValue && id1 != id3 && id1 != other)
        let set: Set<ChatHistoryEntryId> = [id1]
        XCTAssertTrue(set.contains(id2) && !set.contains(id3))

        let ch = makeChatTestChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)), title: "Group", info: .group(.init(flags: [])), bannedRights: TelegramChatBannedRights(flags: sendingRightsFlags.subtracting(.banSendGifs), untilDate: Int32.max))
        XCTAssertTrue(ch.canSendSomething() && sendingRightsFlags.contains(.banSendGifs))
    }
}
