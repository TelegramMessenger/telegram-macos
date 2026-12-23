import LoomCore
import Postbox
import SharedCore
import TelegramCore
import XCTest
@testable import ChatHeaderPanels

final class ChatHeaderPendingRequestsTests: XCTestCase {
    func testPendingRequestsWithADifferentCountAreNotEqual() {
        let first = importer(1)
        let second = importer(2)
        XCTAssertNotEqual(
            ChatHeaderState.Value.pendingRequests(2, [first, second]),
            ChatHeaderState.Value.pendingRequests(1, [first, second])
        )
        XCTAssertEqual(
            ChatHeaderState.Value.pendingRequests(2, [first, second]),
            ChatHeaderState.Value.pendingRequests(2, [first, second])
        )
    }

    func testPendingRequestsWithDifferentImportersAreNotEqual() {
        XCTAssertNotEqual(
            ChatHeaderState.Value.pendingRequests(2, [importer(1), importer(2)]),
            ChatHeaderState.Value.pendingRequests(2, [importer(2)])
        )
        XCTAssertNotEqual(
            ChatHeaderState(main: .pendingRequests(1, [importer(1)])),
            ChatHeaderState(main: .pendingRequests(1, [importer(2)]))
        )
    }

    func testDismissUsesTheCurrentImporterListAfterARequestIsHandled() {
        let remaining = importer(2).peer.peerId
        let handled = importer(1).peer.peerId
        XCTAssertNil(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(handled.toInt64())), .string(String(remaining.toInt64()))]), available: [remaining]))
        XCTAssertEqual(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(remaining.toInt64()))]), available: [remaining]), [remaining])
    }

    private func importer(_ id: Int64) -> PeerInvitationImportersState.Importer {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
        let user = TelegramUser(id: peerId, accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return PeerInvitationImportersState.Importer(peer: RenderedPeer(peer: user), date: 1, joinedViaFolderLink: false)
    }
}
