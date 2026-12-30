import Foundation
import LoomCore
import TelegramCore
import XCTest

enum PickerPeers {
    static func id(_ value: Int64, _ namespace: EnginePeer.Id.Namespace = Namespaces.Peer.CloudUser) -> EnginePeer.Id { EnginePeer.Id(namespace: namespace, id: ._internalFromInt64Value(value)) }

    static func user(_ value: Int64, _ first: String?, last: String? = nil, bot: BotUserInfoFlags? = nil, inlinePlaceholder: String? = nil, flags: UserInfoFlags = [], username: String? = nil, phone: String? = nil, usernames: [TelegramPeerUsername] = [], emojiStatus: PeerEmojiStatus? = nil, color: PeerColor? = nil, photo: [TelegramMediaImageRepresentation] = [], verificationIcon: Int64? = nil) -> TelegramUser {
        TelegramUser(id: id(value), accessHash: nil, firstName: first, lastName: last, username: username, phone: phone, photo: photo, botInfo: bot.map { BotUserInfo(flags: $0, inlinePlaceholder: inlinePlaceholder) }, restrictionInfo: nil, flags: flags, emojiStatus: emojiStatus, usernames: usernames, storiesHidden: nil, nameColor: color, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: verificationIcon)
    }

    static func group(_ value: Int64, _ title: String, role: TelegramGroupRole = .member, flags: TelegramGroupFlags = [], banned: TelegramChatBannedRightsFlags = []) -> TelegramGroup {
        TelegramGroup(id: id(value, Namespaces.Peer.CloudGroup), title: title, photo: [], participantCount: 1, role: role, membership: .Member, flags: flags, defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: 0), migrationReference: nil, creationDate: 0, version: 0)
    }

    static func channel(_ value: Int64, _ title: String, group: Bool = false, broadcastFlags: TelegramChannelBroadcastFlags = [], groupFlags: TelegramChannelGroupFlags = [], flags: TelegramChannelFlags = [], rights: TelegramChatAdminRightsFlags? = nil, banned: TelegramChatBannedRightsFlags? = nil, membership: TelegramChannelParticipationStatus = .member, username: String? = nil, usernames: [TelegramPeerUsername] = [], color: PeerNameColor? = nil, photo: [TelegramMediaImageRepresentation] = [], linked: EnginePeer.Id? = nil, linkedCommunity: EnginePeer.Id? = nil, paidStars: StarsAmount? = nil) -> TelegramChannel {
        TelegramChannel(id: id(value, Namespaces.Peer.CloudChannel), accessHash: nil, title: title, username: username, photo: photo, creationDate: 0, version: 0, participationStatus: membership, info: group ? .group(.init(flags: groupFlags)) : .broadcast(.init(flags: broadcastFlags)), flags: flags, restrictionInfo: nil, adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: banned.map { TelegramChatBannedRights(flags: $0, untilDate: 0) }, usernames: usernames, storiesHidden: nil, nameColor: color, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: paidStars, linkedMonoforumId: linked, linkedCommunityId: linkedCommunity)
    }
}

extension XCTestCase {
    func fields(_ value: Value?) -> LoomRecord {
        if case let .record(record)? = value { return record }
        return LoomRecord()
    }

    func field(_ value: Value?, _ key: String) -> Value? { fields(value)[key] }

    func wait(line: UInt = #line, until isDone: () -> Bool) throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try XCTUnwrap(isDone() ? true : nil, "nothing happened", line: line)
    }
}
