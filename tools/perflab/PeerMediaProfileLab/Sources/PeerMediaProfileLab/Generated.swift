import Cocoa

import SwiftSignalKit

public enum PeerMediaSharedEntryStableId : Hashable {
    case messageId(MessageId)
    case search
    case emptySearch
    case date(MessageIndex)
    case sectionId(MessageIndex)
}

public enum PeerMediaSharedEntry : Comparable, Identifiable {
    case messageEntry(Message, [Message], AutomaticMediaDownloadSettings, GeneralViewType)
    case emptySearchEntry(Bool)
    case date(MessageIndex)
    case sectionId(MessageIndex)
    public var stableId: AnyHashable {
        switch self {
        case let .messageEntry(message, _, _, _):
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
        case let .messageEntry(message, _, _, _):
            return MessageIndex(message).peerLocalPredecessor()
        case .emptySearchEntry:
            return MessageIndex.absoluteLowerBound()
        }
    }
    
    public var message:Message? {
        switch self {
        case let .messageEntry(message, _, _, _):
            return message
        default:
            return nil
        }
    }
}

public func <(lhs:PeerMediaSharedEntry, rhs: PeerMediaSharedEntry) -> Bool {
    return lhs.index < rhs.index
}


public func convertEntries(from update: PeerMediaUpdate, tags: MessageTags, timeDifference: TimeInterval, isExternalSearch: Bool) -> [PeerMediaSharedEntry] {
    var converted:[PeerMediaSharedEntry] = []
   
    
    struct Item {
        let date: PeerMediaSharedEntry
        let section: PeerMediaSharedEntry
        let items:[PeerMediaSharedEntry]
        init(_ date: PeerMediaSharedEntry, _ section: PeerMediaSharedEntry, _ items: [PeerMediaSharedEntry]) {
            self.date = date
            self.section = section
            self.items = items.sorted(by: >)
        }
    }
    
    
    var tempItems:[(PeerMediaSharedEntry, PeerMediaSharedEntry?)] = []

    let messages = expandSharedMediaMessages(update.messages, where: sharedMediaPredicate(for: tags))

    for i in 0 ..< messages.count {

        let message = messages[i]

        let next = i < messages.count - 1 ? messages[i + 1] : nil
        

        
        if let nextMessage = next {
            
            let timestamp = Int32(min(TimeInterval(message.timestamp) - timeDifference, TimeInterval(Int32.max)))
            let nextTimestamp = Int32(min(TimeInterval(nextMessage.timestamp) - timeDifference, TimeInterval(Int32.max)))

            
            let dateId = mediaDateId(for: timestamp)
            let nextDateId = mediaDateId(for: nextTimestamp)
            if dateId != nextDateId {
                let index = MessageIndex(id: message.id, timestamp: Int32(dateId))
                tempItems.append((.date(index), .sectionId(index.peerLocalSuccessor())))
            }
        } else {
            let timestamp = Int32(min(TimeInterval(message.timestamp) - timeDifference, TimeInterval(Int32.max)))
            let dateId = mediaDateId(for: timestamp)
            let index = MessageIndex(id: message.id, timestamp: Int32(dateId))
            tempItems.append((.date(index), .sectionId(index.peerLocalSuccessor())))
        }
        tempItems.append((.messageEntry(message, isExternalSearch ? update.messages : [], update.automaticDownload, .singleItem), nil))

    }
    
    
    var groupItems:[Item] = []
    var current:[PeerMediaSharedEntry] = []
    for item in tempItems.sorted(by: { $0.0 < $1.0 }) {
        switch item.0 {
        case .date:
            if !current.isEmpty {
                groupItems.append(Item(item.0, item.1!, Array(current.reversed())))
                current.removeAll()
            }
        case .messageEntry:
            current.append(item.0)
        default:
            fatalError()
        }
    }
    
    if !current.isEmpty {
        if !groupItems.isEmpty {
            let item = groupItems.last!
            groupItems[groupItems.count - 1] = Item(item.date, item.section, item.items + current.reversed())
        } else {
            groupItems.append(.init(current.last!, .sectionId(current.last!.index.peerLocalSuccessor()), Array(current.reversed())))
        }
    }
    
    
    for (i, group) in groupItems.reversed().enumerated() {
        if i != 0 {
            converted.append(group.date)
        }
      
        
        for item in group.items {
            switch item {
            case let .messageEntry(message, messages, settings, _):
                var viewType = bestGeneralViewType(group.items, for: item)
                
                if i == 0, item == group.items.first {
                    if group.items.count > 1 {
                        viewType = .innerItem
                    } else {
                        viewType = .lastItem
                    }
                }

                converted.append(.messageEntry(message, messages, settings, viewType))
            default:
                fatalError()
            }
        }
    }
    
   
    
    if !tempItems.isEmpty {
    }

    if update.updateType == .search {
        if converted.isEmpty {
            converted.append(.emptySearchEntry(false))
        }
    } else if update.updateType == .loading {
        if converted.isEmpty {
            converted.append(.emptySearchEntry(true))
        }
    }
    converted = converted.sorted(by: <)

  
    
    return converted
}

struct PeerMediaPhotosState : Equatable {
    static func == (lhs: PeerMediaPhotosState, rhs: PeerMediaPhotosState) -> Bool {
        if lhs.view !== rhs.view {
            guard lhs.view?.laterId == rhs.view?.laterId,
                  lhs.view?.earlierId == rhs.view?.earlierId,
                  lhs.view?.holeLater == rhs.view?.holeLater,
                  lhs.view?.holeEarlier == rhs.view?.holeEarlier,
                  lhs.view?.anchorIndex == rhs.view?.anchorIndex else {
                return false
            }
        }
        return lhs.isLoading == rhs.isLoading && lhs.messages == rhs.messages && lhs.searchState == rhs.searchState && lhs.contentSettings == rhs.contentSettings && lhs.scrollPosition == rhs.scrollPosition && lhs.updateType == rhs.updateType && lhs.side == rhs.side && lhs.perRowCount == rhs.perRowCount
    }
    
    var isLoading: Bool
    var messages:[Message]
    var searchState: SearchState
    var contentSettings: ContentSettings
    var scrollPosition: ChatHistoryViewScrollPosition?
    var updateType: ChatHistoryViewUpdateType?
    var side: TableSavingSide?
    var view: MessageHistoryView?
    var perRowCount: Int
    init(isLoading: Bool, messages: [Message], searchState: SearchState, contentSettings: ContentSettings, scrollPosition: ChatHistoryViewScrollPosition?, updateType: ChatHistoryViewUpdateType?, side: TableSavingSide?, perRowCount: Int) {
        self.isLoading = isLoading
        self.messages = messages.reversed().filter { $0.restrictedText(contentSettings) == nil }
        self.searchState = searchState
        self.contentSettings = contentSettings
        self.updateType = updateType
        self.scrollPosition = scrollPosition
        self.side = side
        self.perRowCount = perRowCount
    }
}

struct PeerMediaGifsState : Equatable {
    var isLoading: Bool
    let messages:[Message]
    init(isLoading: Bool, messages: [Message]) {
        self.isLoading = isLoading
        self.messages = messages.reversed()
    }
    func withUpdatedMessages(_ collection: [Message]) -> PeerMediaGifsState {
        return PeerMediaGifsState(isLoading: self.isLoading, messages: collection)
    }
    func withUpdatedLoading(_ isLoading: Bool) -> PeerMediaGifsState {
        var updated = self
        updated.isLoading = isLoading
        return updated
    }
}

import Foundation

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
        guard height.isFinite, height > 0 else {
            return columns
        }
        let count = (height / cellWidth) * CGFloat(columns) + CGFloat(columns)
        guard count.isFinite, count < CGFloat(Int.max / 10) else {
            return columns
        }
        return Int(count)
    }
}


import Foundation

final class ChatDateGroupingCache {
    private struct Boundary {
        let start: Int64
        let end: Int64
        let id: Int64

        func contains(_ timestamp: Int64) -> Bool {
            return timestamp >= start && timestamp < end
        }
    }

    private let lock = NSLock()
    private let calendarProvider: () -> Calendar
    private let notificationCenter: NotificationCenter
    private var observers: [NSObjectProtocol] = []
    private var calendar: Calendar
    private var days: [Boundary] = []
    private var months: [Boundary] = []
    private let capacity = 16

    init(calendarProvider: @escaping () -> Calendar = { Calendar.current }, notificationCenter: NotificationCenter = .default) {
        self.calendarProvider = calendarProvider
        self.calendar = calendarProvider()
        self.notificationCenter = notificationCenter
        for name in [Notification.Name.NSSystemTimeZoneDidChange, NSLocale.currentLocaleDidChangeNotification] {
            observers.append(notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.invalidate()
            })
        }
        invalidate()
    }

    deinit {
        for observer in observers {
            notificationCenter.removeObserver(observer)
        }
    }

    private func invalidate() {
        lock.lock()
        defer { lock.unlock() }
        calendar = calendarProvider()
        days.removeAll(keepingCapacity: true)
        months.removeAll(keepingCapacity: true)
    }

    func dayId(for timestamp: Int32) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let timestamp = Int64(timestamp)
        if let boundary = days.reversed().first(where: { $0.contains(timestamp) }) {
            return boundary.id
        }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let interval = calendar.dateInterval(of: .day, for: date)!
        let start = Int64(interval.start.timeIntervalSince1970)
        if days.count >= capacity {
            days.removeFirst()
        }
        days.append(Boundary(start: start, end: Int64(interval.end.timeIntervalSince1970), id: start))
        return start
    }

    func monthId(for timestamp: Int32) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        let timestamp = Int64(timestamp)
        if let boundary = months.reversed().first(where: { $0.contains(timestamp) }) {
            return boundary.id
        }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let interval: DateInterval?
        let startMonth: Date
        if calendar.identifier == .gregorian || calendar.identifier == .iso8601 {
            let monthInterval = calendar.dateInterval(of: .month, for: date)!
            interval = monthInterval
            startMonth = monthInterval.start
        } else {
            interval = nil
            startMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: date))!
        }
        let lastDay = calendar.date(byAdding: DateComponents(month: 1, day: -1), to: startMonth)!
        let id = Int64(lastDay.timeIntervalSince1970)
        guard let interval = interval else {
            return id
        }
        if months.count >= capacity {
            months.removeFirst()
        }
        months.append(Boundary(start: Int64(interval.start.timeIntervalSince1970), end: Int64(interval.end.timeIntervalSince1970), id: id))
        return id
    }
}

private let chatDateGroupingCache = ChatDateGroupingCache()

public func chatDateId(for timestamp: Int32) -> Int64 {
    return chatDateGroupingCache.dayId(for: timestamp)
}

public func mediaDateId(for timestamp: Int32) -> Int64 {
    return chatDateGroupingCache.monthId(for: timestamp)
}


public struct MessageIndex: Codable, Comparable, Hashable {
    public let id: MessageId
    public let timestamp: Int32
    
    public init(id: MessageId, timestamp: Int32) {
        self.id = id
        self.timestamp = timestamp
    }
    
    public func globalPredecessor() -> MessageIndex {
        let previousPeerId = self.id.peerId.predecessor
        if previousPeerId != self.id.peerId {
            return MessageIndex(id: MessageId(peerId: previousPeerId, namespace: self.id.namespace, id: self.id.id), timestamp: self.timestamp)
        } else if self.id.id != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace, id: self.id.id - 1), timestamp: self.timestamp)
        } else if self.id.namespace != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace - 1, id: Int32.max - 1), timestamp: self.timestamp)
        } else if self.timestamp != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: Int32(Int8.max) - 1, id: Int32.max - 1), timestamp: self.timestamp - 1)
        } else {
            return self
        }
    }

    public func peerLocalPredecessor() -> MessageIndex {
        if self.id.id != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace, id: self.id.id - 1), timestamp: self.timestamp)
        } else if self.id.namespace != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace - 1, id: Int32.max - 1), timestamp: self.timestamp)
        } else if self.timestamp != 0 {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: Int32(Int8.max) - 1, id: Int32.max - 1), timestamp: self.timestamp - 1)
        } else {
            return self
        }
    }
    
    public func globalSuccessor() -> MessageIndex {
        let nextPeerId = self.id.peerId.successor
        if nextPeerId != self.id.peerId {
            return MessageIndex(id: MessageId(peerId: nextPeerId, namespace: self.id.namespace, id: self.id.id), timestamp: self.timestamp)
        } else {
            return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace, id: self.id.id == Int32.max ? self.id.id : (self.id.id + 1)), timestamp: self.timestamp)
        }
    }

    public func peerLocalSuccessor() -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: self.id.namespace, id: self.id.id == Int32.max ? self.id.id : (self.id.id + 1)), timestamp: self.timestamp)
    }
    
    public static func absoluteUpperBound() -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: PeerId.max, namespace: Int32(Int8.max), id: Int32.max), timestamp: Int32.max)
    }
    
    public static func absoluteLowerBound() -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: PeerId(0), namespace: 0, id: 0), timestamp: 0)
    }
    
    public static func lowerBound(peerId: PeerId) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: 0), timestamp: 0)
    }
    
    public static func lowerBound(peerId: PeerId, namespace: MessageId.Namespace) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: 0), timestamp: 0)
    }
    
    public static func upperBound(peerId: PeerId) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: Int32(Int8.max), id: Int32.max), timestamp: Int32.max)
    }
    
    public static func upperBound(peerId: PeerId, namespace: MessageId.Namespace) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: Int32.max), timestamp: Int32.max)
    }
    
    public static func upperBound(peerId: PeerId, timestamp: Int32, namespace: MessageId.Namespace) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: Int32.max), timestamp: timestamp)
    }
    
    func withPeerId(_ peerId: PeerId) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: peerId, namespace: self.id.namespace, id: self.id.id), timestamp: self.timestamp)
    }
    
    func withNamespace(_ namespace: MessageId.Namespace) -> MessageIndex {
        return MessageIndex(id: MessageId(peerId: self.id.peerId, namespace: namespace, id: self.id.id), timestamp: self.timestamp)
    }

    public static func <(lhs: MessageIndex, rhs: MessageIndex) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp < rhs.timestamp
        }
        
        if lhs.id.namespace != rhs.id.namespace {
            return lhs.id.namespace < rhs.id.namespace
        }
        
        if lhs.id.id != rhs.id.id {
            return lhs.id.id < rhs.id.id
        }
        
        return lhs.id.peerId.toInt64() < rhs.id.peerId.toInt64()
    }
}

public func bestGeneralViewType<T>(_ array:[T], for item: T) -> GeneralViewType where T: Equatable {
    for _ in array {
        if item == array.first && item == array.last {
            return .singleItem
        } else if item == array.first {
            return .firstItem
        } else if item == array.last {
            return .lastItem
        } else {
            return .innerItem
        }
    }
    return .singleItem
}

func profileActivities(_ signal: Signal<[(PeerId, PeerInputActivity)], NoError>) -> Signal<[PeerId: PeerInputActivity], NoError> {
return signal
            |> map { activities -> [PeerId : PeerInputActivity] in
                return activities.reduce(into: [:], { current, activity in
                    current[activity.0] = activity.1
                })
        }
        |> distinctUntilChanged
        

}

final class TabHarness: TabHarnessBase {
func stream() -> Signal<TabData, NoError> {
let distinctTabs: Signal<(tabs: [PeerMediaCollectionMode], selected: PeerMediaCollectionMode?, hasLoaded: Bool), NoError> = tabsSignal.get()
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.tabs == rhs.tabs && lhs.selected == rhs.selected && lhs.hasLoaded == rhs.hasLoaded
        })

        let data: Signal<(tabs: [PeerMediaCollectionMode], selected: PeerMediaCollectionMode?, hasLoaded: Bool), NoError> = distinctTabs |> deliverOnMainQueue |> mapToSignal { [weak self] data in
            guard let `self` = self else {
                return .complete()
            }
            if let selected = data.selected, let controller = self.prepareController(for: selected) {
                return controller.ready.get() |> map { _ in
                    return data
                }
            } else {
                return .single(data)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
            if lhs.tabs != rhs.tabs {
                return false
            }
            if lhs.hasLoaded != rhs.hasLoaded {
                return false
            }
            if lhs.selected != rhs.selected {
                return false
            }
            return true
        })
return data
}
}

final class ReferenceTabHarness: TabHarnessBase {
func stream() -> Signal<TabData, NoError> {
        let data: Signal<(tabs: [PeerMediaCollectionMode], selected: PeerMediaCollectionMode?, hasLoaded: Bool), NoError> = tabsSignal.get() |> deliverOnMainQueue |> mapToSignal { [weak self] data in
            guard let `self` = self else {
                return .complete()
            }
            if let selected = data.selected, let controller = self.prepareController(for: selected) {
                return controller.ready.get() |> map { _ in
                    return data
                }
            } else {
                return .single(data)
            }
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
            if lhs.tabs != rhs.tabs {
                return false
            }
            if lhs.hasLoaded != rhs.hasLoaded {
                return false
            }
            if lhs.selected != rhs.selected {
                return false
            }
            return true
        })
        

return data
}
}

public enum PeerMediaCollectionMode : Int32 {
    case stories = -6
    case gifts = -5
    case savedMessages = -4
    case members = -3
    case archiveStories = -2
    case photoOrVideo = -1
    case saved = 0
    case file = 1
    case webpage = 2
    case music = 3
    case voice = 4
    case gifs = 5
    case commonGroups = 6
    case similarChannels = 7
    case similarBots = 8
    case polls = 9
}
