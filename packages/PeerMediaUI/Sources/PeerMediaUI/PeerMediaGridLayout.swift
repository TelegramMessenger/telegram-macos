import Foundation
import Postbox
import ChatHistoryModel
import ChatModeTypes

struct PeerMediaGridSizing {
    let columns: Int
    private let cellWidth: CGFloat

    init(width: CGFloat, maximumColumns: Int) {
        let width = width.isFinite ? max(92, width) : 92
        var columns = max(1, maximumColumns)
        while columns > 1 && (width - CGFloat(columns * 2)) / CGFloat(columns) < 90 {
            columns -= 1
        }
        self.columns = columns
        self.cellWidth = (width - CGFloat(columns * 2)) / CGFloat(columns)
    }

    func itemCount(height: CGFloat) -> Int {
        guard height.isFinite, height > 0 else { return columns }
        let count = (height / cellWidth) * CGFloat(columns) + CGFloat(columns)
        return count.isFinite && count < CGFloat(Int.max / 10) ? Int(count) : columns
    }
}

enum PeerMediaMonthEntry: Comparable {
    case line(index: MessageIndex, stableId: MessageIndex, items: [Message], gap: Int)
    case date(index: MessageIndex)

    static func < (lhs: PeerMediaMonthEntry, rhs: PeerMediaMonthEntry) -> Bool {
        if lhs.index != rhs.index { return lhs.index > rhs.index }
        if lhs.isDate != rhs.isDate { return lhs.isDate }
        return sharedMediaDisplayPrecedes(lhs.stableId, rhs.stableId)
    }

    private var isDate: Bool {
        if case .date = self { return true }
        return false
    }

    var stableId: MessageIndex {
        if case let .line(_, stableId, _, _) = self { return stableId }
        return index
    }

    var index: MessageIndex {
        switch self {
        case let .line(index, _, _, _), let .date(index): return index
        }
    }
}

struct PeerMediaGridBounds {
    let laterIndex: MessageIndex?
    let earlierIndex: MessageIndex?
    let holeLater: Bool
    let holeEarlier: Bool

    static let complete = PeerMediaGridBounds(laterIndex: nil, earlierIndex: nil, holeLater: false, holeEarlier: false)
}

extension PeerMediaGridBounds {
    init(view: MessageHistoryView?) {
        if let view {
            self.init(laterIndex: view.laterId, earlierIndex: view.earlierId, holeLater: view.holeLater, holeEarlier: view.holeEarlier)
        } else {
            self = .complete
        }
    }
}

struct PeerMediaGridHint {
    private(set) var perRowCount = 0
    private(set) var rowStarts = Set<MessageId>()

    mutating func record(_ entries: [PeerMediaMonthEntry], perRowCount: Int) {
        if self.perRowCount != perRowCount {
            self.perRowCount = perRowCount
            rowStarts.removeAll()
        }
        var isFirstRowOfMonth = true
        for entry in entries {
            switch entry {
            case .date:
                isFirstRowOfMonth = true
            case let .line(_, _, items, _):
                let isEdge = isFirstRowOfMonth && items.count < perRowCount
                for (index, message) in items.enumerated() {
                    if index == 0 && !isEdge {
                        rowStarts.insert(message.id)
                    } else {
                        rowStarts.remove(message.id)
                    }
                }
                isFirstRowOfMonth = false
            }
        }
    }
}

func peerMediaMonthEntries(messages: [Message], perRowCount: Int, timeDifference: Int32, bounds: PeerMediaGridBounds, hint: PeerMediaGridHint?) -> [PeerMediaMonthEntry] {
    let perRowCount = max(1, perRowCount)
    guard let first = messages.first else { return [] }
    let rowStarts = hint?.perRowCount == perRowCount ? hint?.rowStarts ?? [] : []
    var entries: [PeerMediaMonthEntry] = []
    entries.reserveCapacity(messages.count / perRowCount + 1)

    func monthOf(_ timestamp: Int32) -> Int64 {
        mediaDateId(for: Int32(clamping: Int64(timestamp) - Int64(timeDifference)))
    }

    func appendMonth(_ range: Range<Int>, dateId: Int64) {
        let last = messages[range.upperBound - 1]
        let month = MessageIndex(id: MessageId(peerId: last.id.peerId, namespace: last.id.namespace, id: 0), timestamp: Int32(clamping: dateId))
        let startLoaded = range.lowerBound > 0 || (bounds.laterIndex.map { monthOf($0.timestamp) != dateId } ?? !bounds.holeLater)
        let endLoaded = range.upperBound < messages.count || (bounds.earlierIndex.map { monthOf($0.timestamp) != dateId } ?? !bounds.holeEarlier)

        let leading: Int
        if startLoaded {
            leading = 0
        } else if let anchor = messages[range].firstIndex(where: { rowStarts.contains($0.id) }) {
            leading = (anchor - range.lowerBound) % perRowCount
        } else if endLoaded {
            leading = range.count % perRowCount
        } else {
            leading = 0
        }

        if range.lowerBound > 0 { entries.append(.date(index: month)) }
        var position = range.lowerBound
        while position < range.upperBound {
            let partial = position == range.lowerBound && leading > 0
            let length = partial ? leading : perRowCount
            let end = position + min(length, range.upperBound - position)
            let chunk = Array(messages[position ..< end])
            entries.append(.line(index: month, stableId: MessageIndex(chunk[0]), items: chunk, gap: partial ? perRowCount - leading : 0))
            position = end
        }
    }

    var start = 0
    var dateId = monthOf(first.timestamp)
    var index = 1
    while index < messages.count {
        let last = index + min(perRowCount, messages.count - index) - 1
        let oldest = messages[last].timestamp
        let lastMonth = monthOf(oldest)
        if lastMonth == dateId {
            let newest = messages[index - 1].timestamp
            while index < last {
                let timestamp = messages[index].timestamp
                guard oldest <= timestamp && timestamp <= newest else { break }
                index += 1
            }
        }
        while index <= last {
            let next = index == last ? lastMonth : monthOf(messages[index].timestamp)
            if next != dateId {
                appendMonth(start ..< index, dateId: dateId)
                start = index
                dateId = next
            }
            index += 1
        }
    }
    appendMonth(start ..< messages.count, dateId: dateId)
    return entries
}
