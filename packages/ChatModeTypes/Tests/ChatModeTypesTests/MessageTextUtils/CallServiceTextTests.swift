import Localization
import Postbox
import TelegramCore
import XCTest
@testable import ChatModeTypes

final class CallServiceTextTests: XCTestCase {
    private let account = user(id: 1, firstName: "Alex")
    private let author = user(id: 2, firstName: "Carol")
    private let ada = user(id: 3, firstName: "Ada")
    private let bob = user(id: 4, firstName: "Bob")
    private let missing = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))

    override func setUp() {
        super.setUp()
        applyStrings([
            .string(key: "ChatList.Service.VoiceChatInvitation", value: "%1$@ invited %2$@ to the voice chat"),
            .string(key: "ChatList.Service.VoiceChatInvitationByYou", value: "You invited %1$@ to the voice chat"),
        ])
    }

    override func tearDown() {
        applyStrings([])
        super.tearDown()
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

    private func inviteText(from author: TelegramUser, to peerIds: [PeerId]) -> String {
        var peers = SimpleDictionary<PeerId, Peer>()
        for peer in [account, self.author, ada, bob] {
            peers[peer.id] = peer
        }
        let action = TelegramMediaAction(action: .inviteToGroupPhoneCall(callId: 1, accessHash: 1, peerIds: peerIds))
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: ada.id, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author,
                              text: "", attributes: [], media: [action],
                              peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                              associatedThreadInfo: nil, associatedStories: [:])
        return serviceMessageText(message, accountPeerId: account.id).0
    }

    private func applyStrings(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(
            languageCode: "en", localizedName: "English",
            localization: .init(version: 0, entries: entries),
            customPluralizationCode: nil
        ), secondaryComponent: nil))
    }
}

private func user(id: Int64, firstName: String) -> TelegramUser {
    TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
                 accessHash: nil, firstName: firstName, lastName: nil, username: nil, phone: nil,
                 photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                 usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                 profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}
