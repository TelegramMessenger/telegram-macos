import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func slowModePendingMessages(_ peerId: EnginePeer.Id) -> Signal<[EngineMessage.Id], NoError> {
        messages.unsentMessageIds(peerId: peerId) |> mapToSignal { ids in
            self.chatMessages(slowModePendingIds(ids, peerId: peerId)) |> map { messages in
                messages.compactMap { $0.flags.contains(.Unsent) ? $0.id : nil }
            }
        } |> distinctUntilChanged
    }
}

func slowModePendingIds<S: Sequence>(_ unsentIds: S, peerId: EnginePeer.Id) -> [EngineMessage.Id] where S.Element == EngineMessage.Id {
    return unsentIds.filter { $0.peerId == peerId }.sorted()
}
