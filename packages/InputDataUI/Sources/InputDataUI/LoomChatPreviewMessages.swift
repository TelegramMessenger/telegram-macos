import LoomCore
import Postbox
import TelegramCore

public func settingsPreviewMessages(_ sample: Value, me: (peer: Peer, name: String)? = nil) -> [Message] {
    guard case let .record(sample) = sample else { return [] }
    let names = (sample["authors"]?.asList ?? []).map(\.text)
    let users = names.enumerated().map { index, name in
        index == 0 && me != nil ? settingsPreviewUser(1, me?.name ?? "", nameColor: me?.peer.nameColor, backgroundEmojiId: me?.peer.backgroundEmojiId) : settingsPreviewUser(Int64(index + 1), name)
    }
    let peers = SimpleDictionary<PeerId, Peer>(Dictionary(uniqueKeysWithValues: users.map { ($0.id, $0 as Peer) }))
    let rows = (sample["messages"]?.asList ?? []).compactMap { value -> LoomRecord? in
        if case let .record(row) = value { row } else { nil }
    }
    func message(_ index: Int, quoting: Bool = true) -> Message? {
        guard rows.indices.contains(index), case let row = rows[index], let author = row["author"]?.asInt, users.indices.contains(author), let time = row["time"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        let incoming = row["incoming"]?.isTruthy == true
        let reply = quoting ? row["replyTo"]?.asInt.flatMap { message($0, quoting: false) } : nil
        let media: [Media] = row["service"]?.asString.map { [TelegramMediaAction(action: .customText(text: $0, entities: [], additionalAttributes: nil))] } ?? []
        return settingsPreviewMessage(row["stableId"]?.asInt.flatMap(UInt32.init(exactly:)) ?? UInt32(index), id: MessageId(peerId: PeerId(1), namespace: 0, id: incoming ? 0 : 1), author: users[author], peers: peers, timestamp: time, text: row["text"]?.text ?? "", incoming: incoming, replyTo: reply, media: media)
    }
    return rows.indices.filter { rows[$0]["hidden"]?.isTruthy != true }.compactMap { message($0) }
}

private func settingsPreviewUser(_ id: Int64, _ name: String, nameColor: PeerColor? = nil, backgroundEmojiId: Int64? = nil) -> TelegramUser {
    TelegramUser(id: PeerId(id), accessHash: nil, firstName: name, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: backgroundEmojiId, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

public func settingsPreviewMessage(_ stableId: UInt32, id: MessageId, author: Peer, peers: SimpleDictionary<PeerId, Peer>, timestamp: Int32, text: String, incoming: Bool = false, replyTo reply: Message? = nil, media: [Media] = [], groupingKey: Int64? = nil) -> Message {
    let attributes: [MessageAttribute] = reply.map { [ReplyMessageAttribute(messageId: $0.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] } ?? []
    return Message(stableId: stableId, stableVersion: 0, id: id, globallyUniqueId: 0, groupingKey: groupingKey, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: reply.map { SimpleDictionary([$0.id: $0]) } ?? SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}
