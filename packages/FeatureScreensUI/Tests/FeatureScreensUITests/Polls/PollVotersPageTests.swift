import Foundation
import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class PollVotersPageTests: XCTestCase {
    private func id(_ value: Int64, _ namespace: EnginePeer.Id.Namespace) -> EnginePeer.Id { EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(value)) }

    private func user(_ value: Int64, _ name: String) -> TelegramUser { TelegramUser(id: id(value, Namespaces.Peer.CloudUser), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil) }
    private func group(role: TelegramGroupRole = .member, flags: TelegramGroupFlags = []) -> TelegramGroup { TelegramGroup(id: id(20, Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: 1, role: role, membership: .Member, flags: flags, defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0) }
    private func channel(_ flags: TelegramChannelFlags) -> TelegramChannel { TelegramChannel(id: id(21, Namespaces.Peer.CloudChannel), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: .init(rights: [.canPostMessages]), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil) }

    private func allows(_ id: EnginePeer.Id, _ peer: EngineRawPeer?, _ data: EngineCachedPeerData? = nil) -> Bool {
        let message = EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "Text", attributes: [], media: [], peers: EngineSimpleDictionary(), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return PollVotersPage.allowsCopying(message, peer: peer, cachedData: data)
    }

    func testPollVotersFollowTheCopyProtectionOfTheChat() {
        let ada = user(12, "Ada"), open = group(), locked = group(role: .creator(rank: nil), flags: [.copyProtectionEnabled])
        XCTAssertTrue(allows(open.id, open))
        XCTAssertFalse(allows(open.id, nil))
        XCTAssertFalse(allows(locked.id, locked))
        for flags: TelegramChannelFlags in [[.copyProtectionEnabled], [.isCreator, .copyProtectionEnabled]] { XCTAssertFalse(allows(channel(flags).id, channel(flags))) }
        for flags: CachedUserFlags in [.copyProtectionEnabled, .myCopyProtectionEnabled] { XCTAssertFalse(allows(ada.id, ada, CachedUserData().withUpdatedFlags(flags))) }
        XCTAssertTrue(allows(ada.id, ada, CachedUserData()))
    }
}
