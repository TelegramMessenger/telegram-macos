import XCTest
import Postbox
import TelegramCore
@testable import ChatUI

final class ChatSlowModePendingIdsTests: XCTestCase {
    private let slowChat = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(42))
    private let otherChat = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7))

    private func id(_ peerId: PeerId, _ id: Int32) -> MessageId {
        return MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: id)
    }

    func testUploadsInOtherChatsDoNotLockSlowMode() {
        let unsent: Set<MessageId> = [id(otherChat, 1), id(otherChat, 2)]
        XCTAssertEqual(slowModePendingIds(unsent, peerId: slowChat), [])
    }

    func testOnlyThisChatsPendingMessagesAreKept() {
        let unsent: Set<MessageId> = [id(otherChat, 1), id(slowChat, 5), id(slowChat, 3)]
        XCTAssertEqual(slowModePendingIds(unsent, peerId: slowChat), [id(slowChat, 3), id(slowChat, 5)])
    }
}
