import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

struct NewsResolvedMessages {
    let ids: [MessageId]
    let messages: [MessageId: Message]
    let peers: [PeerId: Peer]
    let coveredMedia: Set<MessageId>

    init(ids: [MessageId], messages: [MessageId: Message], peers: [PeerId: Peer], covers: (Message) -> Bool) {
        self.ids = ids
        self.messages = messages
        self.peers = peers
        coveredMedia = Set(messages.values.lazy.filter(covers).map(\.id))
    }
}

func newsFeedMessages(context: any AccountContextProtocol, ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> {
    let engine = context.engine
    let peerIds = Set(ids.map(\.peerId))
    let messages = engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Messages(ids: Set(ids)))
    let peers = engine.data.subscribe(EngineDataMap(peerIds.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }))
    return combineLatest(messages, peers)
    |> map { messages, peers in
        NewsResolvedMessages(ids: ids, messages: messages.mapValues { $0._asMessage() }, peers: peers.compactMapValues { $0?._asPeer() },
                             covers: context.coversMedia)
    }
}

func newsPostIdentity(_ entry: EngineFeedEntry) -> String {
    if let groupingKey = entry.groupingKey {
        return "album_\(entry.peerId.toInt64())_\(groupingKey)"
    }
    let first = entry.messageIds[0]
    return "post_\(entry.peerId.toInt64())_\(first.namespace)_\(first.id)"
}
