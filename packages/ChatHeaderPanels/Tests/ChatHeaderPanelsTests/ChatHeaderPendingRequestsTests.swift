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

    func testPanelsWithDifferentContentAreNotEqual() {
        typealias Panel = ChatHeaderState.Value
        let first = EnginePeer(user(1)), second = EnginePeer(user(2)), price = StarsAmount(value: 10, nanos: 0)
        let paid = Panel.removePaidMessages(payer: first, amount: price, isDirectMessages: true)
        XCTAssertEqual(paid, .removePaidMessages(payer: first, amount: price, isDirectMessages: true))
        XCTAssertNotEqual(paid, .removePaidMessages(payer: second, amount: price, isDirectMessages: true))
        XCTAssertNotEqual(paid, .removePaidMessages(payer: first, amount: StarsAmount(value: 25, nanos: 0), isDirectMessages: true))
        XCTAssertNotEqual(paid, .removePaidMessages(payer: first, amount: price, isDirectMessages: false))
        let request = Panel.requestChat(requester: "Ada", chat: "Club", date: 1, isChannel: false)
        XCTAssertEqual(request, .requestChat(requester: "Ada", chat: "Club", date: 1, isChannel: false))
        XCTAssertNotEqual(request, .requestChat(requester: "Ada", chat: "Garden", date: 1, isChannel: false))
        XCTAssertEqual(Panel.promo(.proxy), .promo(.proxy))
        XCTAssertNotEqual(Panel.promo(.proxy), .promo(.psa(type: "covid", message: nil)))
        XCTAssertEqual(Panel.restartTopic, .restartTopic)
    }

    func testDismissUsesTheCurrentImporterListAfterARequestIsHandled() {
        let remaining = importer(2).peer.peerId
        let handled = importer(1).peer.peerId
        XCTAssertNil(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(handled.toInt64())), .string(String(remaining.toInt64()))]), available: [remaining]))
        XCTAssertEqual(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(remaining.toInt64()))]), available: [remaining]), [remaining])
    }

    private func importer(_ id: Int64) -> PeerInvitationImportersState.Importer {
        PeerInvitationImportersState.Importer(peer: RenderedPeer(peer: user(id)), date: 1, joinedViaFolderLink: false)
    }

    private func user(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
