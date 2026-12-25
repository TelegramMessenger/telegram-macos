import AppWiring
import FeatureScreensUI
import Postbox
import TelegramCore
import XCTest

final class ShareWiringTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ShareUIHooks.install(ShareUIHooks())
        AppHooks.install { nil }
    }

    override func tearDown() {
        ShareUIHooks.install(ShareUIHooks())
        super.tearDown()
    }

    private func user(_ id: Int64, name: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func channel(isBroadcast: Bool = false, banned: TelegramChatBannedRightsFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: isBroadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: isBroadcast ? TelegramChatAdminRights(rights: .canPostMessages) : nil, bannedRights: nil,
                        defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func message(_ media: [Media] = []) -> Message {
        Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [],
                localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testTheShareWindowOffersOnlyChatsThatTakeTheMessage() {
        let canForward = ShareUIHooks.shared.canForwardMessageToPeer
        let photo = message([TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])])
        XCTAssertTrue(canForward(message(), user(7, name: "Alice")))
        XCTAssertTrue(canForward(photo, channel()))
        XCTAssertFalse(canForward(photo, channel(banned: .banSendMedia)))
    }
}
