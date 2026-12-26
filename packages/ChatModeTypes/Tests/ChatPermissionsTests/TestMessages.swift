import Postbox
import TelegramCore

let me = testUser(1), friend = testUser(2)

func testUser(_ id: Int64) -> TelegramUser {
    TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func testGroup(_ role: TelegramGroupRole = .member, flags: TelegramGroupFlags = [], banned: TelegramChatBannedRightsFlags? = nil) -> TelegramGroup {
    TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 3, role: role, membership: .Member, flags: flags, defaultBannedRights: banned.map { TelegramChatBannedRights(flags: $0, untilDate: Int32.max) }, migrationReference: nil, creationDate: 0, version: 0)
}

func testChannel(_ rights: TelegramChatAdminRightsFlags?, info: TelegramChannelInfo = .broadcast(.init(flags: [])), flags: TelegramChannelFlags = [], banned: TelegramChatBannedRightsFlags = [], status: TelegramChannelParticipationStatus = .member) -> TelegramChannel {
    TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: status, info: info, flags: flags, restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

func testMessage(in chat: Peer, own: Bool = true, author: Peer? = nil, namespace: Int32 = Namespaces.Message.Cloud, flags: MessageFlags = [], timestamp: Int32 = 0, forward: MessageForwardInfo? = nil, attributes: [MessageAttribute] = [], media: [Media] = []) -> Message {
    Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: namespace, id: 10), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: own ? flags : flags.union(.Incoming), tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: forward, author: author ?? (own ? me : friend), text: "Text", attributes: attributes, media: media, peers: SimpleDictionary([chat.id: chat]), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}

func testFile(_ mimeType: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
}
