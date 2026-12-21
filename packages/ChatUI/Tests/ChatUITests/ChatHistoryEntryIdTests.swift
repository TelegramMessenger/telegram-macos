import Foundation
import XCTest
import Postbox
import TelegramCore
import ChatModeTypes
@testable import ChatPermissions

final class ChatHistoryEntryIdTests: XCTestCase {
    func testStableIdentityMediaIdsAndSetMembership() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)); func msg(_ stableId: UInt32, _ text: String) -> Message { makeChatTestMessage(stableId: stableId, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 100), timestamp: 1000, text: text) }; func index(_ id: Int32) -> MessageIndex { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: 1000 + id) }
        let id1 = ChatHistoryEntryId.mediaId(0, msg(10, "hello")), id2 = ChatHistoryEntryId.mediaId(0, msg(10, "edited")), id3 = ChatHistoryEntryId.mediaId(0, msg(20, "hello")), other = ChatHistoryEntryId.mediaId(1, msg(10, "hello"))
        XCTAssertTrue(id1 == id2 && id1.hashValue == id2.hashValue && id1 != id3 && id1 != other && id1.stableIndex == id2.stableIndex)
        let set: Set<ChatHistoryEntryId> = [id1]; XCTAssertTrue(set.contains(id2) && !set.contains(id3) && !set.contains(other))
        let message = ChatHistoryEntryId.message(msg(10, "hello")), edited = ChatHistoryEntryId.message(msg(10, "edited")), different = ChatHistoryEntryId.message(msg(11, "hello"))
        XCTAssertTrue(message == edited && message.hashValue == edited.hashValue && message != different && message != id1 && message.stableIndex == UInt64(1) << 40)
        let grouped = ChatHistoryEntryId.groupedPhotos(groupInfo: MessageGroupInfo(stableId: 3)), sameGroup = ChatHistoryEntryId.groupedPhotos(groupInfo: MessageGroupInfo(stableId: 3)); XCTAssertTrue(grouped == sameGroup && grouped != .groupedPhotos(groupInfo: MessageGroupInfo(stableId: 4)) && grouped.stableIndex == UInt64(2) << 40)
        XCTAssertTrue(ChatHistoryEntryId.date(index(1)) == .date(index(1)) && ChatHistoryEntryId.date(index(1)) != .date(index(2)) && ChatHistoryEntryId.empty(index(1)) == .empty(index(1)) && ChatHistoryEntryId.empty(index(1)) != .empty(index(2)))
        XCTAssertTrue(ChatHistoryEntryId.topicSeparator(index(1)) == .topicSeparator(index(1)) && ChatHistoryEntryId.topicSeparator(index(1)) != .newThread(index(1)) && ChatHistoryEntryId.newThread(index(1)) == .newThread(index(1)) && ChatHistoryEntryId.maybeId(1) == .maybeId(1) && ChatHistoryEntryId.maybeId(1) != .maybeId(2))
        let singles: [ChatHistoryEntryId] = [.unread, .undefined, .commentsHeader, .repliesHeader, .topThreadInset, .userInfo, .bottom]; for (i, left) in singles.enumerated() { for (j, right) in singles.enumerated() { XCTAssertEqual(left == right, i == j) } }
        let ch = makeChatTestChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42)), title: "Group", info: .group(.init(flags: [])), bannedRights: TelegramChatBannedRights(flags: sendingRightsFlags.subtracting(.banSendGifs), untilDate: Int32.max)); XCTAssertTrue(ch.canSendSomething() && sendingRightsFlags.contains(.banSendGifs))
    }
}
