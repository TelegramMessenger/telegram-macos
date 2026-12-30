import Localization
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class CallServiceTextTests: XCTestCase {
    private let account = MessageTextTestFixtures.user(id: 1, firstName: "Alex")
    private let author = MessageTextTestFixtures.user(id: 2, firstName: "Carol")
    private let ada = MessageTextTestFixtures.user(id: 3, firstName: "Ada")
    private let bob = MessageTextTestFixtures.user(id: 4, firstName: "Bob")
    private let missing = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))

    override func setUp() {
        super.setUp()
        MessageTextTestFixtures.applyStrings([
            .string(key: "ChatList.Service.VoiceChatInvitation", value: "%1$@ invited %2$@ to the voice chat"),
            .string(key: "ChatList.Service.VoiceChatInvitationByYou", value: "You invited %1$@ to the voice chat"),
        ])
        addTeardownBlock { MessageTextTestFixtures.applyStrings([]) }
    }

    func testInviteListEndsWithoutASeparatorWhenTheLastPeerIsMissing() {
        let text = inviteText(from: author, to: [ada.id, bob.id, missing])
        XCTAssertTrue(text.hasSuffix(" invited Ada, Bob to the voice chat"), text)
    }

    func testInviteListSkipsAMissingPeerInTheMiddle() {
        let text = inviteText(from: author, to: [ada.id, missing, bob.id])
        XCTAssertTrue(text.hasSuffix(" invited Ada, Bob to the voice chat"), text)
    }

    func testOwnInviteWithOnlyOneKnownPeerHasNoSeparator() {
        XCTAssertEqual(inviteText(from: account, to: [ada.id, missing]), "You invited Ada to the voice chat")
    }

    func testOwnInviteListsEveryKnownPeer() {
        XCTAssertEqual(inviteText(from: account, to: [ada.id, bob.id]), "You invited Ada, Bob to the voice chat")
    }

    private func inviteText(from author: TelegramUser, to peerIds: [EnginePeer.Id]) -> String {
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        for peer in [account, self.author, ada, bob] {
            peers[peer.id] = peer
        }
        let action = TelegramMediaAction(action: .inviteToGroupPhoneCall(callId: 1, accessHash: 1, peerIds: peerIds))
        let message = MessageTextTestFixtures.message(peerId: ada.id, author: author, media: [action], peers: peers)
        return serviceMessageText(message, accountPeerId: account.id).0
    }
}
