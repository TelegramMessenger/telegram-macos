@testable import ClientApp
import Foundation
import Postbox
import TelegramCore

enum SamplePeers {
    static func id(_ number: Int64, _ space: PeerId.Namespace = Namespaces.Peer.CloudUser) -> PeerId { PeerId(namespace: space, id: PeerId.Id._internalFromInt64Value(number)) }

    static func labels(_ locale: String = "en_US") throws -> ClientLabels {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app").standardized
        let strings = try Environment(app.appendingPathComponent("assets/Localizable.strings"))
        return ClientLabels(strings, events: try ClientEvents(strings, folder: app.appendingPathComponent("fixtures")), account: id(1), locale: Locale(identifier: locale))
    }

    static func user(_ number: Int64, _ name: String? = "Person", isBot: Bool = false, restriction: PeerAccessRestrictionInfo? = nil, flags: UserInfoFlags = []) -> TelegramUser {
        TelegramUser(id: id(number), accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: isBot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: restriction, flags: flags,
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

    static func service(_ action: TelegramMediaActionType, in peer: Peer, by author: Peer, with others: [Peer] = [], replying: Media? = nil) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        for one in [peer, author] + others { peers[one.id] = one }
        let id = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), target = MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 2)
        var associated = SimpleDictionary<MessageId, Message>(), attributes: [MessageAttribute] = []
        if let replying {
            associated[target] = message(target, [replying], peers: peers, author: peer)
            attributes.append(ReplyMessageAttribute(messageId: target, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
        }
        return message(id, [TelegramMediaAction(action: action)], peers: peers, author: author, attributes: attributes, associated: associated)
    }

    private static func message(_ id: MessageId, _ media: [Media], peers: SimpleDictionary<PeerId, Peer>, author: Peer, attributes: [MessageAttribute] = [], associated: SimpleDictionary<MessageId, Message> = SimpleDictionary()) -> Message {
        Message(stableId: 1, stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [.Incoming], tags: [], globalTags: [],
                       localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: attributes, media: media, peers: peers, associatedMessages: associated,
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}
