import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func storedPeer(_ id: EnginePeer.Id) -> Signal<Peer?, NoError> { data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) |> map { $0?._asPeer() } }
    func communityMessages(_ peerId: EnginePeer.Id) -> Signal<[Message], NoError> {
        let ignored = Set(Namespaces.Message.allNonRegular).union(Namespaces.Message.allEphemeral)
        return account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(ignored), orderStatistics: []) |> map { view, _, _ in
            guard let last = view.entries.last?.message else { return [] }
            guard let group = last.groupingKey else { return [last] }
            return view.entries.map(\.message).filter { $0.groupingKey == group }
        }
    }
}
