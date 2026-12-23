public struct HeaderStackSlot: Equatable, Sendable {
    public let key: String, kind: String, tags: String
    public let height: Double
    public init(key: String, kind: String, tags: String = "", height: Double) {
        self.key = key; self.kind = kind; self.tags = tags; self.height = height
    }
}

public struct HeaderStackBounds: Equatable, Sendable {
    public let x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct HeaderStackMotion: Equatable, Sendable {
    public let duration: Double, curve: String
    public static let none = HeaderStackMotion(duration: 0, curve: "easeOut")
    public init(duration: Double, curve: String) { self.duration = duration; self.curve = curve }
}

public struct HeaderStackFacts: Equatable, Sendable {
    public let slots: [HeaderStackSlot], bounds: HeaderStackBounds?
    public let motion: HeaderStackMotion, animated: Bool
    public init(slots: [HeaderStackSlot] = [], bounds: HeaderStackBounds? = nil, motion: HeaderStackMotion = .none, animated: Bool = false) {
        self.slots = slots; self.bounds = bounds; self.motion = motion; self.animated = animated
    }
    public var isVisible: Bool { !slots.isEmpty && (bounds?.height ?? 0) > 0 }
    public var visibleSlots: [HeaderStackSlot] { isVisible ? slots : [] }
    public var visibleBounds: HeaderStackBounds? { isVisible ? bounds : nil }
    public var visibleMotion: HeaderStackMotion { isVisible ? motion : .none }
}

public enum HeaderPendingRequests {
    public static func same<Importer: Equatable>(_ lhsCount: Int, _ lhsImporters: [Importer], _ rhsCount: Int, _ rhsImporters: [Importer]) -> Bool {
        lhsCount == rhsCount && lhsImporters == rhsImporters
    }
}
