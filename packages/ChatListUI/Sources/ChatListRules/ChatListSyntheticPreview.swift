import TelegramCore

package enum ChatListSyntheticPreview {
    package static func readState(unread: Int) -> EnginePeerReadCounters? {
        guard unread > 0 else {
            return nil
        }
        return EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: Int32(unread), markedUnread: false)
    }

    package static func message(peer: EngineRawPeer, text: String, id: Int32 = 1, timestamp: Int32) -> EngineRawMessage {
        var peers = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        peers[peer.id] = peer
        return EngineRawMessage(
            stableId: UInt32(bitPattern: id),
            stableVersion: 0,
            id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Local, id: id),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: timestamp,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: peer,
            text: text,
            attributes: [],
            media: [],
            peers: peers,
            associatedMessages: EngineSimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    package static func messages(peer: EngineRawPeer, text: String, id: Int32 = 1, timestamp: Int32, allowEmpty: Bool = false) -> [EngineMessage] {
        guard allowEmpty || !text.isEmpty else {
            return []
        }
        return [EngineMessage(message(peer: peer, text: text, id: id, timestamp: timestamp))]
    }
}
