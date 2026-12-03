import Foundation
import TGUIKit
import TelegramCore
import InAppSettings
import Postbox
import ChatHistoryModel
import MessageUtils
import TelegramTheme

public enum PeerMediaSharedEntryStableId: Hashable {
    case messageId(MessageId)
    case search
    case emptySearch
    case date(MessageIndex)
    case sectionId(MessageIndex)
}

public enum PeerMediaRowPosition: Equatable {
    case first
    case inner
    case last
    case single

    static func best<T: Equatable>(_ array: [T], for item: T) -> PeerMediaRowPosition {
        if item == array.first && item == array.last {
            return .single
        } else if item == array.first {
            return .first
        } else if item == array.last {
            return .last
        } else {
            return .inner
        }
    }

    static func position(at index: Int, count: Int, isTopGroup: Bool) -> PeerMediaRowPosition {
        if isTopGroup && index == 0 {
            return count > 1 ? .inner : .last
        }
        if count <= 1 {
            return .single
        }
        if index == 0 {
            return .first
        }
        if index == count - 1 {
            return .last
        }
        return .inner
    }

    private var isPlainMode: Bool {
        theme.colors.listBackground == theme.colors.background
    }

    var roundsTop: Bool {
        guard !isPlainMode else { return false }
        return self == .first || self == .single
    }

    var roundsBottom: Bool {
        guard !isPlainMode else { return false }
        return self == .last || self == .single
    }

    var hasBorder: Bool {
        guard !isPlainMode else { return true }
        return self == .first || self == .inner
    }
}

public enum PeerMediaSharedEntry: Comparable, Identifiable {
    case messageEntry(Message, AutomaticMediaDownloadSettings, PeerMediaRowPosition)
    case emptySearchEntry(Bool)
    case date(MessageIndex)
    case sectionId(MessageIndex)

    public var stableId: AnyHashable {
        switch self {
        case let .messageEntry(message, _, _):
            return PeerMediaSharedEntryStableId.messageId(message.id)
        case let .date(index):
            return PeerMediaSharedEntryStableId.date(index)
        case let .sectionId(index):
            return PeerMediaSharedEntryStableId.sectionId(index)
        case .emptySearchEntry:
            return PeerMediaSharedEntryStableId.emptySearch
        }
    }

    public var index: MessageIndex {
        switch self {
        case let .date(index):
            return index
        case let .sectionId(index):
            return index
        case let .messageEntry(message, _, _):
            return MessageIndex(message).peerLocalPredecessor()
        case .emptySearchEntry:
            return MessageIndex.absoluteLowerBound()
        }
    }

    public var message: Message? {
        switch self {
        case let .messageEntry(message, _, _):
            return message
        default:
            return nil
        }
    }
}

public func < (lhs: PeerMediaSharedEntry, rhs: PeerMediaSharedEntry) -> Bool {
    lhs.index < rhs.index
}

private enum PendingMediaEntry {
    case date(MessageIndex)
    case message(Message)

    var sortIndex: MessageIndex {
        switch self {
        case let .date(index):
            return index
        case let .message(message):
            return MessageIndex(message).peerLocalPredecessor()
        }
    }
}

private struct MediaMonthGroup {
    let date: PeerMediaSharedEntry
    let messages: [Message]

    init(date: PeerMediaSharedEntry, messages: [Message]) {
        self.date = date
        self.messages = messages.sorted { MessageIndex($0).peerLocalPredecessor() > MessageIndex($1).peerLocalPredecessor() }
    }
}

private func peerMediaDateId(for message: Message, timeDifference: TimeInterval) -> Int64 {
    let timestamp = Int32(min(TimeInterval(message.timestamp) - timeDifference, TimeInterval(Int32.max)))
    return mediaDateId(for: timestamp)
}

private func pendingMediaEntries(for messages: [Message], timeDifference: TimeInterval) -> [PendingMediaEntry] {
    var pending: [PendingMediaEntry] = []
    pending.reserveCapacity(messages.count + 4)
    for i in messages.indices {
        let message = messages[i]
        let dateId = peerMediaDateId(for: message, timeDifference: timeDifference)
        let startsNewMonth: Bool
        if i + 1 < messages.count {
            startsNewMonth = dateId != peerMediaDateId(for: messages[i + 1], timeDifference: timeDifference)
        } else {
            startsNewMonth = true
        }
        if startsNewMonth {
            pending.append(.date(MessageIndex(id: message.id, timestamp: Int32(dateId))))
        }
        pending.append(.message(message))
    }
    return pending
}

private func groupedMediaEntries(from pending: [PendingMediaEntry], settings: AutomaticMediaDownloadSettings) -> [MediaMonthGroup] {
    var groups: [MediaMonthGroup] = []
    var current: [Message] = []
    for entry in pending.sorted(by: { $0.sortIndex < $1.sortIndex }) {
        switch entry {
        case let .date(index):
            if !current.isEmpty {
                groups.append(MediaMonthGroup(date: .date(index), messages: Array(current.reversed())))
                current.removeAll(keepingCapacity: true)
            }
        case let .message(message):
            current.append(message)
        }
    }
    if let last = current.last {
        if let lastGroup = groups.last {
            groups[groups.count - 1] = MediaMonthGroup(date: lastGroup.date, messages: lastGroup.messages + current.reversed())
        } else {
            groups.append(MediaMonthGroup(date: .messageEntry(last, settings, .single), messages: Array(current.reversed())))
        }
    }
    return groups
}

public func convertEntries(from update: PeerMediaUpdate, tags: MessageTags, timeDifference: TimeInterval) -> [PeerMediaSharedEntry] {
    let messages = expandSharedMediaMessages(update.messages, where: sharedMediaPredicate(for: tags))
    let pending = pendingMediaEntries(for: messages, timeDifference: timeDifference)
    let groups = groupedMediaEntries(from: pending, settings: update.automaticDownload)

    var converted: [PeerMediaSharedEntry] = []
    converted.reserveCapacity(messages.count + groups.count)
    for (groupIndex, group) in groups.reversed().enumerated() {
        let isTopGroup = groupIndex == 0
        if !isTopGroup {
            converted.append(group.date)
        }
        let count = group.messages.count
        for (itemIndex, message) in group.messages.enumerated() {
            let position = PeerMediaRowPosition.position(at: itemIndex, count: count, isTopGroup: isTopGroup)
            converted.append(.messageEntry(message, update.automaticDownload, position))
        }
    }

    if converted.isEmpty {
        switch update.updateType {
        case .search:
            converted.append(.emptySearchEntry(false))
        case .loading:
            converted.append(.emptySearchEntry(true))
        case .history:
            break
        }
    }
    return converted.sorted(by: <)
}

public enum PeerMediaUpdateState {
    case search
    case history
    case loading
}

public struct PeerMediaUpdate {
    public let messages: [Message]
    public let updateType: PeerMediaUpdateState
    public let laterId: MessageIndex?
    public let earlierId: MessageIndex?
    public let automaticDownload: AutomaticMediaDownloadSettings
    public let searchState: SearchState
    public let contentSettings: ContentSettings

    public init(messages: [Message] = [], updateType: PeerMediaUpdateState = .loading, laterId: MessageIndex? = nil, earlierId: MessageIndex? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings, searchState: SearchState = SearchState(state: .None, request: nil), contentSettings: ContentSettings = ContentSettings.default) {
        self.messages = messages.filter { $0.restrictedText(contentSettings) == nil }
        self.updateType = updateType
        self.laterId = laterId
        self.earlierId = earlierId
        self.automaticDownload = automaticDownload
        self.searchState = searchState
        self.contentSettings = contentSettings
    }
}
