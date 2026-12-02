import Foundation
import Postbox
import TelegramCore

enum ChatHistoryLiveEdge {
    static let scanLimit = 32

    static let namespaces: [MessageId.Namespace] = [Namespaces.Message.Cloud, Namespaces.Message.Local]

    static func heldBack(_ transaction: Transaction, peerId: PeerId, above newest: MessageIndex) -> [MessageHistoryEntry] {
        var messages: [Message] = []
        for namespace in namespaces {
            var stopped = false
            transaction.scanTopMessages(peerId: peerId, namespace: namespace, limit: scanLimit) { message in
                guard !stopped, message.index > newest else {
                    stopped = true
                    return false
                }
                messages.append(message)
                return true
            }
        }
        messages.sort { $0.index < $1.index }
        var entries: [MessageHistoryEntry] = []
        entries.reserveCapacity(messages.count)
        for message in messages {
            entries.append(MessageHistoryEntry(message: message, isRead: false, location: nil, monthLocation: nil,
                                               attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false)))
        }
        return entries
    }

    static func appending(_ heldBack: [MessageHistoryEntry], to entries: [MessageHistoryEntry]) -> [MessageHistoryEntry] {
        guard !heldBack.isEmpty, let newest = entries.last?.index else { return entries }
        var result = entries
        for entry in heldBack where entry.index > newest {
            result.append(entry)
        }
        return result
    }
}
