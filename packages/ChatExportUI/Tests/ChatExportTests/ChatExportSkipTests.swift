import TelegramCore
import XCTest
@testable import ChatExport

final class ChatExportSkipTests: XCTestCase {
    private let userId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))
    private let otherId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9))

    private func user(_ id: EnginePeer.Id) -> EnginePeer {
        .user(TelegramUser(id: id, accessHash: nil, firstName: "Ada", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func message(id: Int32, peer: EnginePeer, media: [EngineMedia] = [], attributes: [EngineMessage.Attribute] = [], associated: [EngineMessage] = [], flags: EngineMessage.Flags = []) -> EngineMessage {
        return EngineMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: id, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "Text", attributes: attributes, media: media, peers: [peer.id: peer], associatedMessages: Dictionary(uniqueKeysWithValues: associated.map { ($0.id, $0) }), associatedMessageIds: associated.map(\.id), associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testSkipsPrivateCopyProtectedMessagesAndSameChatRepliesOnly() {
        let ada = user(userId)
        let other = user(otherId)
        let locked = CachedUserData().withUpdatedFlags(.copyProtectionEnabled)
        let mineLocked = CachedUserData().withUpdatedFlags(.myCopyProtectionEnabled)
        let plain = message(id: 1, peer: ada)
        XCTAssertFalse(chatExportSkipsMessage(plain, cachedData: nil))
        XCTAssertTrue(chatExportSkipsMessage(plain, cachedData: locked))
        XCTAssertTrue(chatExportSkipsMessage(plain, cachedData: mineLocked))

        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(5))
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [.copyProtectionEnabled], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let groupMessage = message(id: 2, peer: .legacyGroup(group))
        XCTAssertTrue(chatExportSkipsMessage(groupMessage, cachedData: nil))

        let otherReply = message(id: 3, peer: other)
        let actionToOther = message(id: 4, peer: ada, media: [.action(TelegramMediaAction(action: .groupCreated(title: "x")))], attributes: [ReplyMessageAttribute(messageId: otherReply.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], associated: [otherReply])
        XCTAssertFalse(chatExportSkipsMessage(actionToOther, cachedData: nil))
        XCTAssertTrue(chatExportSkipsMessage(actionToOther, cachedData: locked))
    }

    func testCrossChatTargetIsNotBlockedByUnrelatedUserCachedData() {
        let other = user(otherId)
        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(8))
        let group = TelegramGroup(id: groupId, title: "Open", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let otherReply = message(id: 10, peer: other)
        let action = message(id: 11, peer: .legacyGroup(group), media: [.action(TelegramMediaAction(action: .groupCreated(title: "x")))], attributes: [ReplyMessageAttribute(messageId: otherReply.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)], associated: [otherReply])
        XCTAssertFalse(chatExportSkipsMessage(action, cachedData: CachedUserData().withUpdatedFlags(.copyProtectionEnabled)))
    }
}
