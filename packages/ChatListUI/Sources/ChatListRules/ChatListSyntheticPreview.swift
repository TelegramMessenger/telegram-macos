import Postbox
import TelegramCore

package enum ChatListSyntheticPreview {
    package static func readState(unread: Int) -> EnginePeerReadCounters? {
        guard unread > 0 else {
            return nil
        }
        return EnginePeerReadCounters(
            state: CombinedPeerReadState(states: [(
                Namespaces.Message.Cloud,
                .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: Int32(unread), markedUnread: false)
            )]),
            isMuted: false
        )
    }

    package static func message(peer: Peer, text: String, id: Int32 = 1, timestamp: Int32) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        return Message(
            stableId: UInt32(bitPattern: id),
            stableVersion: 0,
            id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Local, id: id),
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
            associatedMessages: SimpleDictionary(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }

    package static func messages(peer: Peer, text: String, id: Int32 = 1, timestamp: Int32, allowEmpty: Bool = false) -> [EngineMessage] {
        guard allowEmpty || !text.isEmpty else {
            return []
        }
        return [EngineMessage(message(peer: peer, text: text, id: id, timestamp: timestamp))]
    }
}
