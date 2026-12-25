import Localization
import Postbox
import TelegramCore
import TelegramUtils
import XCTest
@testable import ChatModeTypes

final class PaymentServiceTextTests: XCTestCase {
    func testOwnPaidMessageRefundNamesTheOtherUser() {
        applyStrings([.string(key: "Notification.PaidMessageRefundYou", value: "You refunded %1$@ to %2$@")])
        defer { applyStrings([]) }
        let account = user(id: 1, firstName: "Alex")
        let peer = user(id: 2, firstName: "Ada")
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[account.id] = account
        peers[peer.id] = peer
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_000,
                              flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: account,
                              text: "", attributes: [], media: [TelegramMediaAction(action: .paidMessagesRefunded(count: 1, stars: 10))],
                              peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                              associatedThreadInfo: nil, associatedStories: [:])

        let text = serviceMessageText(message, accountPeerId: account.id).0
        XCTAssertTrue(text.hasPrefix("You refunded "), text)
        XCTAssertTrue(text.hasSuffix(" to Ada"), text)
    }

    func testPaidStarsCarryTheMarkOfTheStarIcon() {
        XCTAssertEqual(paymentServiceAmount(42, currency: XTR), XTR + "42")
    }

    private func applyStrings(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(
            languageCode: "en", localizedName: "English",
            localization: .init(version: 0, entries: entries),
            customPluralizationCode: nil
        ), secondaryComponent: nil))
    }

    private func user(id: Int64, firstName: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
                     accessHash: nil, firstName: firstName, lastName: nil, username: nil, phone: nil,
                     photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                     usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                     profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}
