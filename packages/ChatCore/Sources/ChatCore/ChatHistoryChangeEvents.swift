import Foundation
import HostedRows
import TelegramCore
import ChatHistoryChanges
import ChatModeTypes

typealias ChatHistoryChangeRow = HistoryRowSnapshot

enum ChatHistoryChangeEvents {
    static let followTolerance: CGFloat = 2

    static func messageKey(_ id: AnyHashable) -> UInt32? {
        if case let .message(message)? = id.base as? ChatHistoryEntryId { return message.stableId }
        return nil
    }

    static func row(_ item: HostedRowItem) -> ChatHistoryChangeRow {
        let height = Double(ChatLoomHistoryModel.rowHeight(item))
        if let row = item as? ChatHistoryMessageRow {
            return messageRow(row, height: height)
        }
        if let separator = item as? ChatHistorySeparatorEntryRow {
            if case .DateEntry = separator.entry {
                return ChatHistoryChangeRow(id: item.stableId, messageKey: messageKey, kind: .dateHeader, height: height)
            }
            return ChatHistoryChangeRow(id: item.stableId, messageKey: messageKey, kind: .separator, height: height)
        }
        return ChatHistoryChangeRow(id: item.stableId, messageKey: messageKey, kind: item is ChatHistoryServiceEntryRow ? .service : .accessory, height: height)
    }

    private static func messageRow(_ row: ChatHistoryMessageRow, height: Double) -> ChatHistoryChangeRow {
        guard let message = row.message, message.adAttribute == nil else {
            return ChatHistoryChangeRow(id: row.stableId, messageKey: messageKey, kind: .accessory, height: height)
        }
        let kind: HistoryRowKind
        if message.attributes.contains(where: { $0 is TypingDraftMessageAttribute }) {
            kind = .placeholder
        } else if message.media.contains(where: { $0 is TelegramMediaAction }) {
            kind = .service
        } else {
            kind = .message
        }
        let incoming = message.flags.contains(.Incoming)
        let delivery: HistoryRowDelivery
        if message.flags.contains(.Failed) {
            delivery = .failed
        } else if message.flags.contains(.Unsent) {
            delivery = .sending
        } else {
            delivery = incoming ? .none : .sent
        }
        var content = Hasher()
        content.combine(message.text)
        content.combine(message.media.count)
        for media in message.media {
            content.combine(media.id)
        }
        if let edited = message.attributes.first(where: { $0 is EditedMessageAttribute }) as? EditedMessageAttribute {
            content.combine(edited.date)
        }
        var attributes = Hasher()
        attributes.combine(message.attributes.count)
        attributes.combine(message.flags.rawValue)
        return ChatHistoryChangeRow(id: row.stableId, messageKey: messageKey, kind: kind, direction: incoming ? .incoming : .outgoing, delivery: delivery,
                                    groupKey: message.groupInfo.map { Int64($0.stableId) }, contentRevision: Int64(content.finalize()),
                                    attributeRevision: Int64(attributes.finalize()), height: height)
    }
}

final class ChatHistoryChangeCache {
    private(set) var rows: [ChatHistoryChangeRow] = []
    private var objects: [ObjectIdentifier] = []
    var idleSession: HistoryChangeSession?

    func takeSession() -> HistoryChangeSession {
        defer { idleSession = nil }
        return idleSession ?? HistoryChangeSession(messageKey: ChatHistoryChangeEvents.messageKey)
    }

    var containsNewest = true

    func sync(_ list: [HostedRowItem]) -> [ChatHistoryChangeRow] {
        if rows.count != list.count {
            rows.removeAll(keepingCapacity: true)
            objects.removeAll(keepingCapacity: true)
            rows.reserveCapacity(list.count)
            objects.reserveCapacity(list.count)
            for item in list {
                rows.append(ChatHistoryChangeEvents.row(item))
                objects.append(ObjectIdentifier(item))
            }
            return rows
        }
        for index in list.indices where objects[index] != ObjectIdentifier(list[index]) {
            rows[index] = ChatHistoryChangeEvents.row(list[index])
            objects[index] = ObjectIdentifier(list[index])
        }
        return rows
    }

    func remove(at index: Int) {
        guard index < rows.count else { return }
        rows.remove(at: index)
        objects.remove(at: index)
    }

    func insert(_ item: HostedRowItem, at index: Int) {
        let at = min(index, rows.count)
        rows.insert(ChatHistoryChangeEvents.row(item), at: at)
        objects.insert(ObjectIdentifier(item), at: at)
    }
}
