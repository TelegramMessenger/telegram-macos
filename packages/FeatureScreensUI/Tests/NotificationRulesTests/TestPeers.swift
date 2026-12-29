import TelegramCore

func testPeerId(_ ns: EnginePeer.Id.Namespace, _ raw: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: ns, id: ._internalFromInt64Value(raw)) }

func testUser(_ raw: Int64, first: String = "User", last: String? = nil, username: String? = nil, botFlags: BotUserInfoFlags? = nil) -> TelegramUser {
    TelegramUser(id: testPeerId(Namespaces.Peer.CloudUser, raw), accessHash: nil, firstName: first, lastName: last, username: username, phone: nil, photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

func testChannel(_ raw: Int64, title: String = "Channel", broadcast: Bool, flags: TelegramChannelFlags = []) -> TelegramChannel {
    TelegramChannel(id: testPeerId(Namespaces.Peer.CloudChannel, raw), accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

func testMessage(_ id: Int32 = 7, in chat: EnginePeer, from author: EnginePeer?, threadId: Int64? = nil, topic: EngineMessage.AssociatedThreadInfo? = nil, flags: EngineMessage.Flags = [], imported: Bool = false, attributes: [EngineMessage.Attribute] = [], peers: [EnginePeer] = []) -> EngineMessage {
    let forward = EngineMessage.ForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: 0, authorSignature: nil, psaType: nil, flags: .isImported)
    return EngineMessage(stableId: 7, stableVersion: 0, id: EngineMessage.Id(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: threadId, timestamp: 0, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: imported ? forward : nil, author: author, text: "", attributes: attributes, media: [], peers: Dictionary(([chat] + peers).map { ($0.id, $0) }, uniquingKeysWith: { $1 }), associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: topic, associatedStories: [:])
}
