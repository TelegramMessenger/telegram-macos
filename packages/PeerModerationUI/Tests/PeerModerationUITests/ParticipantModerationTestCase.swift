import XCTest
import TelegramCore

class ParticipantModerationTestCase: XCTestCase {
    let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    func peer(_ id: Int64 = 2) -> EnginePeer {
        return .user(TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: "Author", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    func channel(rights: TelegramChatAdminRightsFlags = [.canBanUsers], flags: TelegramChannelFlags = [], broadcast: Bool = false) -> TelegramChannel {
        return TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: rights.isEmpty ? nil : TelegramChatAdminRights(rights: rights), bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func participant(_ id: Int64 = 2, admin: Bool = false, editable: Bool = false, promotedByAccount: Bool = false) -> ChannelParticipant {
        let adminInfo = admin ? ChannelParticipantAdminInfo(rights: TelegramChatAdminRights(rights: [.canBanUsers]), promotedBy: promotedByAccount ? accountPeerId : peer(4).id, canBeEditedByAccountPeer: editable) : nil
        return .member(id: peer(id).id, invitedAt: 0, adminInfo: adminInfo, banInfo: nil, rank: nil, subscriptionUntilDate: nil)
    }
}
