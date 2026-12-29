import TelegramCore

func testPeerId(_ ns: EnginePeer.Id.Namespace, _ raw: Int64) -> EnginePeer.Id { EnginePeer.Id(namespace: ns, id: ._internalFromInt64Value(raw)) }

func testUser(_ raw: Int64, first: String, botFlags: BotUserInfoFlags? = nil) -> TelegramUser {
    TelegramUser(id: testPeerId(Namespaces.Peer.CloudUser, raw), accessHash: .personal(1), firstName: first, lastName: nil, username: nil, phone: nil, photo: [], botInfo: botFlags.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) },
                 restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}
