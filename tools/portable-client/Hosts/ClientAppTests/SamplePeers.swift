import Postbox
import TelegramCore

enum SamplePeers {
    static func id(_ number: Int64, _ space: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId { PeerId(namespace: space, id: PeerId.Id._internalFromInt64Value(number)) }

    static func user(_ number: Int64, _ name: String? = "Person", isBot: Bool = false, restriction: PeerAccessRestrictionInfo? = nil) -> TelegramUser {
        TelegramUser(id: id(number), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: restriction, flags: [],
                     emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    static func group(_ number: Int64, members: Int) -> TelegramGroup {
        TelegramGroup(id: id(number, Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: members, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    }

    static func channel(_ number: Int64) -> TelegramChannel {
        TelegramChannel(id: id(number, Namespaces.Peer.CloudChannel), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
                        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func service(_ action: TelegramMediaActionType, in peer: Peer, by author: Peer) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        for one in [peer, author] { peers[one.id] = one }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [],
                       localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)], peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
