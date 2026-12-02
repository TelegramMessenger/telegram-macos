import Foundation

public enum HistoryRowKind: UInt8, Hashable {
    case message
    case service
    case dateHeader
    case separator
    case placeholder
    case accessory
}

public enum HistoryRowDirection: UInt8, Hashable {
    case incoming
    case outgoing
    case none
}

public enum HistoryRowDelivery: UInt8, Hashable {
    case none
    case sending
    case sent
    case failed
}

public struct HistoryChangeRow<ID: Hashable> {
    public var id: ID
    public var kind: HistoryRowKind
    public var direction: HistoryRowDirection
    public var delivery: HistoryRowDelivery
    public var groupKey: Int64?
    public var contentRevision: Int64
    public var attributeRevision: Int64
    public var height: Double
    public var replaces: ID?

    public init(id: ID, kind: HistoryRowKind = .message, direction: HistoryRowDirection = .none, delivery: HistoryRowDelivery = .none,
                groupKey: Int64? = nil, contentRevision: Int64 = 0, attributeRevision: Int64 = 0, height: Double = 0, replaces: ID? = nil) {
        self.id = id
        self.kind = kind
        self.direction = direction
        self.delivery = delivery
        self.groupKey = groupKey
        self.contentRevision = contentRevision
        self.attributeRevision = attributeRevision
        self.height = height
        self.replaces = replaces
    }

    var isContent: Bool {
        kind != .accessory
    }
}

public struct HistoryChangeViewport<ID: Hashable> {
    public var visible: Set<ID>
    public var anchor: ID?
    public var following: Bool
    public var containsNewest: Bool

    public init(visible: Set<ID> = [], anchor: ID? = nil, following: Bool = false, containsNewest: Bool = true) {
        self.visible = visible
        self.anchor = anchor
        self.following = following
        self.containsNewest = containsNewest
    }
}
