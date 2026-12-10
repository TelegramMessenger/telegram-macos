import TGUIKit
import TelegramCore
import Postbox
import ChatHistoryModel
import MessageUtils

enum PeerMediaMonthEntry: Comparable, Identifiable {
    case line(index: MessageIndex, stableId: MessageIndex, items: [Message], galleryType: PeerMediaGalleryAppearType, gap: Int)
    case date(index: MessageIndex)
    case section(index: MessageIndex)

    static func < (lhs: PeerMediaMonthEntry, rhs: PeerMediaMonthEntry) -> Bool {
        if lhs.index != rhs.index {
            return lhs.index > rhs.index
        }
        if lhs.order != rhs.order {
            return lhs.order < rhs.order
        }
        return sharedMediaDisplayPrecedes(lhs.stableId, rhs.stableId)
    }

    private var order: Int {
        switch self {
        case .section:
            return 0
        case .date:
            return 1
        case .line:
            return 2
        }
    }

    var stableId: MessageIndex {
        switch self {
        case let .line(_, stableId, _, _, _):
            return stableId
        default:
            return self.index
        }
    }

    var index: MessageIndex {
        switch self {
        case let .line(index, _, _, _, _):
            return index
        case let .date(index):
            return index
        case let .section(index):
            return index
        }
    }
}

struct PeerMediaGridBounds {
    let laterIndex: MessageIndex?
    let earlierIndex: MessageIndex?
    let holeLater: Bool
    let holeEarlier: Bool

    static let complete = PeerMediaGridBounds(laterIndex: nil, earlierIndex: nil, holeLater: false, holeEarlier: false)

    init(laterIndex: MessageIndex?, earlierIndex: MessageIndex?, holeLater: Bool, holeEarlier: Bool) {
        self.laterIndex = laterIndex
        self.earlierIndex = earlierIndex
        self.holeLater = holeLater
        self.holeEarlier = holeEarlier
    }

    init(view: MessageHistoryView?) {
        if let view {
            self.init(laterIndex: view.laterId, earlierIndex: view.earlierId, holeLater: view.holeLater, holeEarlier: view.holeEarlier)
        } else {
            self = .complete
        }
    }
}

struct PeerMediaGridHint {
    let perRowCount: Int
    private(set) var rowStarts: [MessageId: Bool]

    init(perRowCount: Int) {
        self.perRowCount = perRowCount
        self.rowStarts = [:]
    }

    func recording(_ entries: [PeerMediaMonthEntry], perRowCount: Int) -> PeerMediaGridHint {
        var result = perRowCount == self.perRowCount ? self : PeerMediaGridHint(perRowCount: perRowCount)
        var isFirstRowOfMonth = true
        for entry in entries {
            switch entry {
            case .date, .section:
                isFirstRowOfMonth = true
            case let .line(_, _, items, _, _):
                let isEdge = isFirstRowOfMonth && items.count < perRowCount
                for (index, message) in items.enumerated() {
                    result.rowStarts[message.id] = index == 0 && !isEdge
                }
                isFirstRowOfMonth = false
            }
        }
        return result
    }
}

func peerMediaMonthEntries(messages: [Message], perRowCount: Int, timeDifference: Int32, bounds: PeerMediaGridBounds, hint: PeerMediaGridHint?) -> [PeerMediaMonthEntry] {
    let galleryType: PeerMediaGalleryAppearType = .history
    let perRowCount = max(1, perRowCount)

    var months: [(index: MessageIndex, items: [Message])] = []
    var current: [Message] = []
    var currentDateId: Int64?
    for message in messages {
        let dateId = mediaDateId(for: message.timestamp - timeDifference)
        if let currentDateId, currentDateId != dateId, let last = current.last {
            months.append((MessageIndex(id: MessageId(peerId: last.id.peerId, namespace: last.id.namespace, id: 0), timestamp: Int32(currentDateId)), current))
            current.removeAll()
        }
        currentDateId = dateId
        current.append(message)
    }
    if let currentDateId, let last = current.last {
        months.append((MessageIndex(id: MessageId(peerId: last.id.peerId, namespace: last.id.namespace, id: 0), timestamp: Int32(currentDateId)), current))
    }

    let rowStarts = hint?.perRowCount == perRowCount ? hint?.rowStarts ?? [:] : [:]
    func monthOf(_ index: MessageIndex) -> Int64 {
        return mediaDateId(for: index.timestamp - timeDifference)
    }

    var entries: [PeerMediaMonthEntry] = []
    for (monthIndex, month) in months.enumerated() {
        let items = month.items
        let dateId = Int64(month.index.timestamp)
        let startLoaded = monthIndex > 0 || (bounds.laterIndex.map { monthOf($0) != dateId } ?? !bounds.holeLater)
        let endLoaded = monthIndex < months.count - 1 || (bounds.earlierIndex.map { monthOf($0) != dateId } ?? !bounds.holeEarlier)

        let leading: Int
        if startLoaded {
            leading = 0
        } else if let anchor = items.firstIndex(where: { rowStarts[$0.id] == true }) {
            leading = anchor % perRowCount
        } else if endLoaded {
            leading = items.count % perRowCount
        } else {
            leading = 0
        }

        if monthIndex > 0 {
            entries.append(.date(index: month.index))
        }
        var position = 0
        while position < items.count {
            let length = position == 0 && leading > 0 ? leading : perRowCount
            let chunk = Array(items[position ..< min(position + length, items.count)])
            let gap = position == 0 && leading > 0 ? perRowCount - leading : 0
            entries.append(.line(index: month.index, stableId: MessageIndex(chunk[0]), items: chunk, galleryType: galleryType, gap: gap))
            position += length
        }
    }
    return entries
}
