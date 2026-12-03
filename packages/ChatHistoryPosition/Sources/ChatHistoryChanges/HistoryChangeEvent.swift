import Foundation

public enum HistoryChangeLocation: UInt8, Hashable {
    case visible
    case above
    case below
}

public enum HistoryChangeEvent<ID: Hashable>: Hashable {
    case appendedAtBottom([ID], HistoryRowDirection)
    case ownSendStarted([ID])
    case ownSendCompleted([ID])
    case ownSendFailed([ID])
    case insertedAbove([ID])
    case insertedBelow([ID])
    case inserted([ID], HistoryChangeLocation)
    case deleted([ID], HistoryChangeLocation)
    case edited(ID, HistoryChangeLocation)
    case resized(ID, HistoryChangeLocation)
    case attributesChanged(ID, HistoryChangeLocation)
    case regrouped(removed: [ID], inserted: [ID], HistoryChangeLocation)
    case dateHeaderChanged(removed: [ID], inserted: [ID])
    case replaced(old: ID, new: ID, HistoryChangeLocation)
    case moved([ID])
    case windowReplaced(removed: Int, inserted: Int)
}

public struct HistoryChanges<ID: Hashable> {
    public var events: [HistoryChangeEvent<ID>]
    public var arrivals: [ID]
    public var ownSends: [ID]
    public var commonCount: Int

    public init(events: [HistoryChangeEvent<ID>] = [], arrivals: [ID] = [], ownSends: [ID] = [], commonCount: Int = 0) {
        self.events = events
        self.arrivals = arrivals
        self.ownSends = ownSends
        self.commonCount = commonCount
    }

    public var isEmpty: Bool { events.isEmpty }

    public var hasLiveEdgeArrivals: Bool { !arrivals.isEmpty }

    public var replacesWindow: Bool {
        events.contains { event in
            if case .windowReplaced = event { return true }
            return false
        }
    }
}
