import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func loadedPeer(_ id: EnginePeer.Id) -> Signal<EnginePeer, NoError> { data.get(EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { $0.map(Signal<EnginePeer, NoError>.single) ?? .never() } }
    func communityMessages(_ peerId: EnginePeer.Id) -> Signal<[EngineMessage], NoError> {
        let ignored = Set(Namespaces.Message.allNonRegular).union(Namespaces.Message.allEphemeral)
        return account.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(ignored), orderStatistics: []) |> map { view, _, _ in
            guard let last = view.entries.last?.message else { return [] }
            guard let group = last.groupingKey else { return [EngineMessage(last)] }
            return view.entries.compactMap { $0.message.groupingKey == group ? EngineMessage($0.message) : nil }
        }
    }
}
