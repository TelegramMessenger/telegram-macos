import Postbox
import TelegramCore

enum PickerPeers {
    static func id(_ value: Int64, _ namespace: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId { PeerId(namespace: namespace, id: ._internalFromInt64Value(value)) }

    static func user(_ value: Int64, _ first: String?, last: String? = nil, bot: BotUserInfoFlags? = nil, flags: UserInfoFlags = [], username: String? = nil, usernames: [TelegramPeerUsername] = [], color: PeerColor? = nil, photo: [TelegramMediaImageRepresentation] = []) -> TelegramUser {
        TelegramUser(id: id(value), accessHash: nil, firstName: first, lastName: last, username: username, phone: nil, photo: photo, botInfo: bot.map { BotUserInfo(flags: $0, inlinePlaceholder: nil) }, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: usernames, storiesHidden: nil, nameColor: color, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func group(_ value: Int64, _ title: String, role: TelegramGroupRole = .member, banned: TelegramChatBannedRightsFlags = []) -> TelegramGroup {
        TelegramGroup(id: id(value, Namespaces.Peer.CloudGroup), title: title, photo: [], participantCount: 1, role: role, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), migrationReference: nil, creationDate: 0, version: 0)
    }

    static func channel(_ value: Int64, _ title: String, group: Bool = false, flags: TelegramChannelFlags = [], rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags? = nil, membership: TelegramChannelParticipationStatus = .member, username: String? = nil, usernames: [TelegramPeerUsername] = [], color: PeerNameColor? = nil, photo: [TelegramMediaImageRepresentation] = [], linked: PeerId? = nil) -> TelegramChannel {
        TelegramChannel(id: id(value, Namespaces.Peer.CloudChannel), accessHash: nil, title: title, username: username, photo: photo, creationDate: 0, version: 0, participationStatus: membership, info: group ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: banned.map { TelegramChatBannedRights(flags: $0, untilDate: 0) }, usernames: usernames, storiesHidden: nil, nameColor: color, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: linked)
    }
}
