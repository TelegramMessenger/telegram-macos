import Foundation
import LoomAppKit; import ColorEquality
import TelegramCore
import InAppSettings
import Postbox
import ChatHistoryModel
import ChatModeTypes
import TelegramTheme

enum PeerMediaSharedEntryStableId: Hashable {
    case messageId(MessageId)
    case date(MessageIndex)
}

public enum PeerMediaRowPosition: String {
    case first, inner, last, single

    static func position(at index: Int, count: Int, isTopGroup: Bool) -> PeerMediaRowPosition {
        if isTopGroup && index == 0 { return count > 1 ? .inner : .last }
        if count <= 1 { return .single }
        if index == 0 { return .first }
        if index == count - 1 { return .last }
        return .inner
    }

    static var isPlainMode: Bool {
        theme.colors.listBackground == theme.colors.background
    }
}

public enum PeerMediaSharedEntry: Comparable {
    case messageEntry(Message, PeerMediaRowPosition)
    case date(MessageIndex)

    public var stableId: AnyHashable {
        switch self {
        case let .messageEntry(message, _): return PeerMediaSharedEntryStableId.messageId(message.id)
        case let .date(index): return PeerMediaSharedEntryStableId.date(index)
        }
    }

    public var index: MessageIndex {
        switch self {
        case let .date(index): return index
        case let .messageEntry(message, _): return MessageIndex(message).peerLocalPredecessor()
        }
    }

    public var message: Message? {
        if case let .messageEntry(message, _) = self { return message }
        return nil
    }
}

public func < (lhs: PeerMediaSharedEntry, rhs: PeerMediaSharedEntry) -> Bool {
    lhs.index < rhs.index
}

private struct MediaMonthGroup {
    let date: PeerMediaSharedEntry
    let messages: [Message]
}

private func peerMediaDateId(for message: Message, timeDifference: TimeInterval) -> Int64 {
    let adjusted = TimeInterval(message.timestamp) - timeDifference
    return mediaDateId(for: Int32(max(TimeInterval(Int32.min), min(TimeInterval(Int32.max), adjusted))))
}

func peerMediaListEntries(from update: PeerMediaUpdate, tags: MessageTags, timeDifference: TimeInterval) -> [PeerMediaSharedEntry] {
    let messages = expandSharedMediaMessages(update.messages, where: sharedMediaPredicate(for: tags))
    guard let first = messages.first else { return [] }

    var pending: [PeerMediaSharedEntry] = []
    pending.reserveCapacity(messages.count + 4)
    var dateId = peerMediaDateId(for: first, timeDifference: timeDifference)
    for i in messages.indices {
        let message = messages[i]
        let nextDate = i + 1 < messages.count ? peerMediaDateId(for: messages[i + 1], timeDifference: timeDifference) : nil
        if dateId != nextDate {
            pending.append(.date(MessageIndex(id: message.id, timestamp: Int32(clamping: dateId))))
        }
        pending.append(.messageEntry(message, .single))
        if let nextDate { dateId = nextDate }
    }
    pending.sort(by: <)

    var groups: [MediaMonthGroup] = []
    var current: [Message] = []
    for entry in pending {
        switch entry {
        case let .date(index):
            if !current.isEmpty {
                groups.append(MediaMonthGroup(date: .date(index), messages: Array(current.reversed())))
                current.removeAll(keepingCapacity: true)
            }
        case let .messageEntry(message, _):
            current.append(message)
        }
    }
    if let last = current.last {
        if let lastGroup = groups.last {
            var merged = lastGroup.messages + current.reversed()
            merged.sort { MessageIndex($0).peerLocalPredecessor() > MessageIndex($1).peerLocalPredecessor() }
            groups[groups.count - 1] = MediaMonthGroup(date: lastGroup.date, messages: merged)
        } else {
            groups.append(MediaMonthGroup(date: .messageEntry(last, .single), messages: Array(current.reversed())))
        }
    }

    var converted: [PeerMediaSharedEntry] = []
    converted.reserveCapacity(messages.count + groups.count)
    for (groupIndex, group) in groups.reversed().enumerated() {
        let isTopGroup = groupIndex == 0
        if !isTopGroup { converted.append(group.date) }
        let count = group.messages.count
        for (itemIndex, message) in group.messages.enumerated() {
            converted.append(.messageEntry(message, PeerMediaRowPosition.position(at: itemIndex, count: count, isTopGroup: isTopGroup)))
        }
    }
    for index in converted.indices.dropFirst() where !(converted[index] < converted[index - 1]) {
        converted.sort(by: <)
        converted.reverse()
        break
    }
    return converted
}

public enum PeerMediaUpdateState {
    case search, history, loading
}

struct PeerMediaUpdate {
    let messages: [Message]
    let updateType: PeerMediaUpdateState
    let earlierId: MessageIndex?
    let automaticDownload: AutomaticMediaDownloadSettings
    let searchState: SearchState

    init(messages: [Message] = [], updateType: PeerMediaUpdateState = .loading, earlierId: MessageIndex? = nil, automaticDownload: AutomaticMediaDownloadSettings = .defaultSettings, searchState: SearchState = SearchState(state: .None, request: nil), contentSettings: ContentSettings = ContentSettings.default) {
        self.messages = messages.filter { $0.restrictedText(contentSettings) == nil }
        self.updateType = updateType
        self.earlierId = earlierId
        self.automaticDownload = automaticDownload
        self.searchState = searchState
    }
}
