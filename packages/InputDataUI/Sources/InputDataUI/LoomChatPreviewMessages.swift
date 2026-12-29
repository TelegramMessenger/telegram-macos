import LoomCore
import TelegramCore

public func settingsPreviewMessages(_ sample: Value, me: (peer: EnginePeer, name: String)? = nil, author: EnginePeer? = nil, webpage: ((LoomRecord) -> TelegramMediaWebpage)? = nil) -> [EngineMessage] {
    guard case let .record(sample) = sample else { return [] }
    let names = (sample["authors"]?.asList ?? []).map(\.text)
    let users: [EnginePeer] = author.map { [$0] } ?? names.enumerated().map { index, name in
        index == 0 && me != nil ? settingsPreviewUser(1, me?.name ?? "", nameColor: me?.peer.nameColor, backgroundEmojiId: me?.peer.backgroundEmojiId) : settingsPreviewUser(Int64(index + 1), name)
    }
    let peers = Dictionary(uniqueKeysWithValues: users.map { ($0.id, $0) })
    let rows = (sample["messages"]?.asList ?? []).compactMap { try? LoomRecordFields($0).record }
    func message(_ index: Int, quoting: Bool = true) -> EngineMessage? {
        guard rows.indices.contains(index), case let row = rows[index], let author = row["author"]?.asInt, users.indices.contains(author), let time = row["time"]?.asInt.flatMap(Int32.init(exactly:)) else { return nil }
        let incoming = row["incoming"]?.isTruthy == true
        let reply = quoting ? row["replyTo"]?.asInt.flatMap { message($0, quoting: false) } : nil
        var media: [EngineMedia] = row["service"]?.asString.map { [.action(TelegramMediaAction(action: .customText(text: $0, entities: [], additionalAttributes: nil)))] } ?? []
        if case let .record(link)? = row["webpage"], let webpage { media.append(.webpage(webpage(link))) }
        return settingsPreviewMessage(row["stableId"]?.asInt.flatMap(UInt32.init(exactly:)) ?? UInt32(index), id: EngineMessage.Id(peerId: users[0].id, namespace: 0, id: row["id"]?.asInt.flatMap(Int32.init(exactly:)) ?? (incoming ? 0 : 1)), author: users[author], peers: peers, timestamp: time, text: row["text"]?.text ?? "", incoming: incoming, replyTo: reply, media: media, groupingKey: row["group"]?.asInt.map(Int64.init))
    }
    return rows.indices.filter { rows[$0]["hidden"]?.isTruthy != true }.compactMap { message($0) }
}

private func settingsPreviewUser(_ id: Int64, _ name: String, nameColor: PeerColor? = nil, backgroundEmojiId: Int64? = nil) -> EnginePeer {
    .user(TelegramUser(id: EnginePeer.Id(id), accessHash: nil, firstName: name, lastName: "", username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nameColor, backgroundEmojiId: backgroundEmojiId, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

public func settingsPreviewMessage(_ stableId: UInt32, id: EngineMessage.Id, author: EnginePeer, peers: [EnginePeer.Id: EnginePeer], timestamp: Int32, text: String, incoming: Bool = false, replyTo reply: EngineMessage? = nil, media: [EngineMedia] = [], groupingKey: Int64? = nil) -> EngineMessage {
    let attributes: [EngineMessage.Attribute] = reply.map { [ReplyMessageAttribute(messageId: $0.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] } ?? []
    return EngineMessage(stableId: stableId, stableVersion: 0, id: id, globallyUniqueId: 0, groupingKey: groupingKey, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: text, attributes: attributes, media: media, peers: peers, associatedMessages: reply.map { [$0.id: $0] } ?? [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
}
