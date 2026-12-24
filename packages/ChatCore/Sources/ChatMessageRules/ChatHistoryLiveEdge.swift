import Postbox
import TelegramCore
import SwiftSignalKit

extension TelegramEngine {
    public func chatLiveEdge(peerId: PeerId, above newest: MessageIndex) -> Signal<[MessageHistoryEntry], NoError> {
        account.postbox.transaction { transaction in
            var entries: [MessageHistoryEntry] = []
            for namespace in [Namespaces.Message.Cloud, Namespaces.Message.Local] {
                transaction.scanTopMessages(peerId: peerId, namespace: namespace, limit: 32) { message in
                    guard message.index > newest else { return false }
                    entries.append(MessageHistoryEntry(message: message, isRead: false, location: nil, monthLocation: nil,
                        attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)))
                    return true
                }
            }
            return entries.sorted { $0.index < $1.index }
        }
    }
}
