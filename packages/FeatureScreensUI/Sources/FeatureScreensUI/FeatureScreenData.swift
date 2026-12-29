import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func loadedPeer(_ id: EnginePeer.Id) -> Signal<EnginePeer, NoError> { data.get(EngineData.Item.Peer.Peer(id: id)) |> mapToSignal { $0.map(Signal<EnginePeer, NoError>.single) ?? .never() } }
}
