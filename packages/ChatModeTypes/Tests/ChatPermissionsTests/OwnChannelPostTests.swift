import XCTest
import Postbox
import TelegramCore
@testable import ChatPermissions

final class OwnChannelPostTests: XCTestCase {
    private func channel(_ rights: TelegramChatAdminRightsFlags?) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func canManage(_ rights: TelegramChatAdminRightsFlags?, own: Bool, media: [Media] = []) -> Bool {
        let channel = channel(rights)
        let post = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: own ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: channel, text: "Post", attributes: [], media: media, peers: SimpleDictionary([channel.id: channel]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return canManageOwnChannelPost(post, channel: channel)
    }

    func testPostRightCoversOnlyOwnPosts() {
        XCTAssertTrue(canManage([.canPostMessages], own: true))
        XCTAssertFalse(canManage([.canPostMessages], own: false))
    }

    func testOwnPostNeedsPostRight() {
        XCTAssertFalse(canManage([.canInviteUsers], own: true))
        XCTAssertFalse(canManage(nil, own: true))
    }

    func testServiceMessageIsExcluded() {
        XCTAssertFalse(canManage([.canPostMessages], own: true, media: [TelegramMediaAction(action: .pinnedMessageUpdated)]))
    }
}
