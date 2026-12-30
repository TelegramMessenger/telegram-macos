import Foundation
import TelegramCore
import TelegramUtils
@testable import ChatUI

func makeChatTestMessage(
    stableId: UInt32, stableVersion: UInt32 = 0, id: EngineMessage.Id, groupingKey: Int64? = nil, groupInfo: EngineMessage.GroupInfo? = nil,
    threadId: Int64? = nil, timestamp: Int32, flags: EngineMessage.Flags = [], tags: EngineMessage.Tags = [],
    forwardInfo: EngineMessage.ForwardInfo? = nil, author: EngineRawPeer? = nil, text: String = "", attributes: [EngineMessage.Attribute] = [],
    media: [EngineRawMedia] = [], peers: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer> = EngineSimpleDictionary(),
    associatedMessages: EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage> = EngineSimpleDictionary(), associatedMessageIds: [EngineMessage.Id] = [],
    associatedThreadInfo: EngineRawMessage.AssociatedThreadInfo? = nil, associatedStories: [EngineStoryId: EngineCodableEntry] = [:], associatedMedia: [EngineMedia.Id: EngineRawMedia] = [:]
) -> EngineRawMessage {
    EngineRawMessage(
        stableId: stableId, stableVersion: stableVersion, id: id, globallyUniqueId: nil, groupingKey: groupingKey,
        groupInfo: groupInfo, threadId: threadId, timestamp: timestamp, flags: flags, tags: tags, globalTags: [],
        localTags: [], customTags: [], forwardInfo: forwardInfo, author: author, text: text, attributes: attributes,
        media: media, peers: peers, associatedMessages: associatedMessages, associatedMessageIds: associatedMessageIds,
        associatedMedia: associatedMedia, associatedThreadInfo: associatedThreadInfo, associatedStories: associatedStories
    )
}

func makeChatTestUser(
    id: EnginePeer.Id, accessHash: TelegramPeerAccessHash? = nil, firstName: String?, lastName: String? = nil,
    username: String? = nil, photo: [TelegramMediaImageRepresentation] = [], botInfo: BotUserInfo? = nil,
    flags: UserInfoFlags = [], verificationIconFileId: Int64? = nil
) -> TelegramUser {
    TelegramUser(
        id: id, accessHash: accessHash, firstName: firstName, lastName: lastName, username: username, phone: nil,
        photo: photo, botInfo: botInfo, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [],
        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        subscriberCount: nil, verificationIconFileId: verificationIconFileId
    )
}

func makeChatTestMediaFile(
    fileId: EngineMedia.Id, resource: TelegramMediaResource, previewRepresentations: [TelegramMediaImageRepresentation] = [],
    mimeType: String, size: Int64?, attributes: [TelegramMediaFileAttribute]
) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: fileId, partialReference: nil, resource: resource, previewRepresentations: previewRepresentations,
        videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: size, attributes: attributes,
        alternativeRepresentations: []
    )
}

func makeChatTestUniqueGift(_ file: TelegramMediaFile) -> StarGift.UniqueGift {
    StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: [
        .model(name: "Pepe", file: file, rarity: .rare, crafted: false),
        .backdrop(name: "Azure", id: 1, innerColor: 0x2d8bd4, outerColor: 0x1b4f80, patternColor: 0x3fa0f0, textColor: 0xffffff, rarity: .uncommon),
        .pattern(name: "Stars", file: file, rarity: .permille(20))
    ], availability: .init(issued: 10, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil,
       valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
}

func makeChatTestChannel(
    id: EnginePeer.Id, accessHash: TelegramPeerAccessHash? = nil, title: String, username: String? = nil,
    photo: [TelegramMediaImageRepresentation] = [], creationDate: Int32 = 0,
    participationStatus: TelegramChannelParticipationStatus = .member, info: TelegramChannelInfo,
    flags: TelegramChannelFlags = [], adminRights: TelegramChatAdminRights? = nil,
    bannedRights: TelegramChatBannedRights? = nil, defaultBannedRights: TelegramChatBannedRights? = nil,
    nameColor: PeerNameColor? = nil, approximateBoostLevel: Int32? = nil, verificationIconFileId: Int64? = nil,
    sendPaidMessageStars: StarsAmount? = nil, linkedMonoforumId: EnginePeer.Id? = nil
) -> TelegramChannel {
    TelegramChannel(
        id: id, accessHash: accessHash, title: title, username: username, photo: photo, creationDate: creationDate,
        version: 0, participationStatus: participationStatus, info: info, flags: flags, restrictionInfo: nil,
        adminRights: adminRights, bannedRights: bannedRights, defaultBannedRights: defaultBannedRights, usernames: [],
        storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: approximateBoostLevel, subscriptionUntilDate: nil,
        verificationIconFileId: verificationIconFileId, sendPaidMessageStars: sendPaidMessageStars,
        linkedMonoforumId: linkedMonoforumId
    )
}

func makeChatTestGroup(
    id: EnginePeer.Id, title: String, photo: [TelegramMediaImageRepresentation] = [], participantCount: Int,
    role: TelegramGroupRole = .member, membership: TelegramGroupMembership = .Member,
    defaultBannedRights: TelegramChatBannedRights? = nil, supergroup: EnginePeer.Id? = nil
) -> TelegramGroup {
    TelegramGroup(
        id: id, title: title, photo: photo, participantCount: participantCount, role: role, membership: membership, flags: [],
        defaultBannedRights: defaultBannedRights, migrationReference: supergroup.map { .init(peerId: $0, accessHash: 1) }, creationDate: 0, version: 0
    )
}

struct ChatResizeTestConversation {
    let interaction: ChatInteraction
    let groupId: EnginePeer.Id
    let friend: TelegramUser
    let me: TelegramUser
    let peers: EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>
    let forward: EngineMessage.ForwardInfo?

    func message(
        _ id: Int32, incoming: Bool, text: String = "", media: [EngineRawMedia] = [], attributes: [EngineMessage.Attribute] = [],
        forward: EngineMessage.ForwardInfo? = nil, groupInfo: EngineMessage.GroupInfo? = nil, timestamp: Int32? = nil,
        associatedMessages: EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage> = .init(), associatedIds: [EngineMessage.Id] = []
    ) -> EngineRawMessage {
        makeChatTestMessage(
            stableId: UInt32(id), id: EngineMessage.Id(peerId: groupId, namespace: Namespaces.Message.Cloud, id: id),
            groupingKey: groupInfo.map { Int64($0.stableId) }, groupInfo: groupInfo, timestamp: timestamp ?? (1_800_000_000 + id * 30),
            flags: incoming ? [.Incoming] : [], forwardInfo: forward, author: incoming ? friend : me,
            text: text, attributes: attributes, media: media, peers: peers,
            associatedMessages: associatedMessages, associatedMessageIds: associatedIds
        )
    }
}

extension ChatHistoryMediaModeTests {
    func resizeConversation(id: Int64, title: String, forwardName: String? = nil) throws -> ChatResizeTestConversation {
        let context = try sharedCardAccount()
        let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
        let group = makeChatTestGroup(id: groupId, title: title, participantCount: 6)
        let friend = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id + 1)), name: "Alice")
        let me = user(context.peerId, name: "Me")
        let interaction = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[groupId] = group
        peers[friend.id] = friend
        peers[me.id] = me
        let forward = forwardName.map { name in
            let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id + 2)), name: name)
            peers[author.id] = author
            return EngineMessage.ForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 1_799_000_000,
                                      authorSignature: nil, psaType: nil, flags: [])
        }
        return ChatResizeTestConversation(interaction: interaction, groupId: groupId, friend: friend, me: me, peers: peers, forward: forward)
    }
}

func resizeReactions() -> ReactionsMessageAttribute {
    ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [
        MessageReaction(value: .builtin("👍"), count: 14, chosenOrder: nil),
        MessageReaction(value: .builtin("🔥"), count: 5, chosenOrder: 0)
    ], recentPeers: [], topPeers: [])
}

func resizeMarkup(actionTitle: String, inline: Bool) -> ReplyMarkupMessageAttribute {
    ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [
        ReplyMarkupButton(title: "Open", titleWhenForwarded: nil, action: .url("https://example.com"), style: nil),
        ReplyMarkupButton(title: actionTitle, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: EngineMemoryBuffer(data: Data([1, 2]))), style: nil)
    ])], flags: inline ? [.inline] : [], placeholder: nil)
}
