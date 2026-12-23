import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func slowModePendingMessages(_ peerId: PeerId) -> Signal<[MessageId], NoError> {
        account.postbox.unsentMessageIdsView() |> mapToSignal { view in
            self.chatMessages(slowModePendingIds(view.ids, peerId: peerId)) |> map { messages in
                messages.compactMap { $0.flags.contains(.Unsent) ? $0.id : nil }
            }
        } |> distinctUntilChanged
    }
}

func slowModePendingIds<S: Sequence>(_ unsentIds: S, peerId: PeerId) -> [MessageId] where S.Element == MessageId {
    return unsentIds.filter { $0.peerId == peerId }.sorted()
}
