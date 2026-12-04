#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import TelegramCore

enum ChatCompactAdCorpus {
    static let families: ChatLoomBubbleFamilies = [.webpage, .links, .entities, .groups]

    private static let titles = ["Bubble Shop", "A Sponsor With A Rather Long Channel Title", "Lab Bot", "Daily News"]
    private static let texts = [
        "Fresh deals every day.",
        "Discover the best channel about science, history and everything in between. Join thousands of readers who learn something new every morning.",
        "Try the bot",
        "Short line\nSecond line after a break\nThird line",
        "Breaking stories from around the world, delivered as they happen, with no noise."
    ]
    private static let buttons = ["View Channel", "Open Bot", "Join", "Learn more about this offer"]

    static func isAd(_ i: Int32) -> Bool {
        ChatBubbleCorpus.position(i) % 3 == 1
    }

    static func author(_ i: Int32) -> TelegramChannel {
        let k = Int(i / 3)
        let colors: [PeerNameColor] = [.blue, .red, .green, .violet, .orange, .cyan]
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(7_770_400 + Int64(k % 8))), accessHash: nil,
                               title: titles[k % titles.count], username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .left,
                               info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                               defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: colors[k % colors.count], backgroundEmojiId: nil,
                               profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                               verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    static func message(_ i: Int32, chat: Peer, timestamp: Int32) -> Message? {
        guard isAd(i) else { return nil }
        let k = Int(i / 3)
        let author = author(i)
        let text = texts[k % texts.count] + (k % 4 == 3 ? " \(i)" : "")
        var attributes: [MessageAttribute] = [AdMessageAttribute(opaqueId: Data([UInt8(truncatingIfNeeded: i)]), messageType: k % 5 == 2 ? .recommended : .sponsored,
                                                                 url: "https://t.me/telegram", buttonText: buttons[k % buttons.count], sponsorInfo: k % 2 == 0 ? "Sponsor info" : nil,
                                                                 additionalInfo: nil, canReport: k % 3 != 1, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)]
        if let range = (text as NSString).range(of: "science").toOptional {
            attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: range.location ..< range.location + range.length, type: .Bold)]))
        }
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        peers[author.id] = author
        return Message(stableId: UInt32(i), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Local, id: i), globallyUniqueId: nil,
                       groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                       forwardInfo: nil, author: author, text: text, attributes: attributes, media: [], peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
}

private extension NSRange {
    var toOptional: NSRange? { location == NSNotFound ? nil : self }
}
#endif
