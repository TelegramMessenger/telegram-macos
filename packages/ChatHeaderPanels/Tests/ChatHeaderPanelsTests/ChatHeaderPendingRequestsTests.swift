import ChatCore
import SharedCore
import TelegramCore
import XCTest
@testable import ChatHeaderPanels

final class ChatHeaderPendingRequestsTests: XCTestCase {
    private typealias Panel = ChatHeaderState.Value

    func testPendingRequestsWithADifferentCountAreNotEqual() {
        let peers = [importer(1), importer(2)], panel = Panel.pendingRequests(2, peers)
        XCTAssertNotEqual(panel, .pendingRequests(1, peers))
        XCTAssertEqual(panel, .pendingRequests(2, peers))
    }

    func testPendingRequestsWithDifferentImportersAreNotEqual() {
        let first = importer(1), second = importer(2)
        XCTAssertNotEqual(Panel.pendingRequests(2, [first, second]), .pendingRequests(2, [second]))
        XCTAssertNotEqual(ChatHeaderState(main: .pendingRequests(1, [first])), ChatHeaderState(main: .pendingRequests(1, [second])))
    }

    func testPanelsWithDifferentContentAreNotEqual() {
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
        let remaining = importer(2).peer.peerId, handled = importer(1).peer.peerId
        XCTAssertNil(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(handled.toInt64())), .string(String(remaining.toInt64()))]), available: [remaining]))
        XCTAssertEqual(ChatPendingRequestsLoomView.dismissalPeers(.list([.string(String(remaining.toInt64()))]), available: [remaining]), [remaining])
    }

    func testPendingPeersExpireBeforeTheNextHeaderIsPresented() {
        let old = [importer(73), importer(2)], new = [importer(19)]
        let chat = ChatPresentationInterfaceState(chatLocation: .peer(old[0].peer.peerId), chatMode: .history)
        let two = chat.updatingHeader { $0.inviteRequestsPending = 2 }.withUpdatedInviteRequestsPendingPeers(old)
        XCTAssertEqual(two.updatingHeader { $0.inviteRequestsPending = 2 }.inviteRequestsPendingPeers, old)
        for total: Int32? in [1, 0, nil] {
            let changed = two.updatingHeader { $0.inviteRequestsPending = total }
            XCTAssertNil(changed.inviteRequestsPendingPeers)
            let waiting = changed.updatingHeader { $0.inviteRequestsPending = 1 }
            XCTAssertNil(waiting.inviteRequestsPendingPeers)
            XCTAssertEqual(waiting.withUpdatedInviteRequestsPendingPeers(new).inviteRequestsPendingPeers, new)
        }
    }

    private func importer(_ id: Int64) -> PeerInvitationImportersState.Importer {
        PeerInvitationImportersState.Importer(peer: .init(peer: EnginePeer(user(id))), date: 1, joinedViaFolderLink: false)
    }

    private func user(_ id: Int64) -> TelegramUser {
        TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
