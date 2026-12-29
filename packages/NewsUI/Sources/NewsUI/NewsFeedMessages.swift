import SwiftSignalKit
import TelegramContext
import TelegramCore

struct NewsResolvedMessages {
    let ids: [EngineMessage.Id]
    let messages: [EngineMessage.Id: EngineMessage]
    let peers: [EnginePeer.Id: EnginePeer?]
    let coveredMedia: Set<EngineMessage.Id>

    init(ids: [EngineMessage.Id], messages: [EngineMessage.Id: EngineMessage], peers: [EnginePeer.Id: EnginePeer?], covers: (EngineMessage) -> Bool) {
        self.ids = ids
        self.messages = messages
        self.peers = peers
        coveredMedia = messages.values.reduce(into: Set()) { ids, message in
            if covers(message) { ids.insert(message.id) }
        }
    }
}

func newsFeedMessages(context: any AccountContextProtocol, ids: [EngineMessage.Id]) -> Signal<NewsResolvedMessages, NoError> {
    let engine = context.engine
    let peerIds = Set(ids.map(\.peerId))
    let messages = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(ids)))
    let peers = engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
    return combineLatest(messages, peers)
    |> map { messages, peers in
        NewsResolvedMessages(ids: ids, messages: messages, peers: peers) { context.coversMedia(of: $0._asMessage()) }
    }
}

func newsPostIdentity(_ entry: EngineFeedEntry) -> String {
    if let groupingKey = entry.groupingKey {
        return "album_\(entry.peerId.toInt64())_\(groupingKey)"
    }
    let first = entry.messageIds[0]
    return "post_\(entry.peerId.toInt64())_\(first.namespace)_\(first.id)"
}
