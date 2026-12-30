public enum PositionRows {
    case window([RowSpec])
    case changes(count: Int, removed: [RowKey], inserted: [(index: Int, row: RowSpec)],
                 updated: [(key: RowKey, heightPx: Px, location: ChangeLocation)])
}

public struct PositionTransaction {
    public var rows: PositionRows
    public var window: WindowEdges
    public var lines: Lines?
    public var intents: [Intent]
    public var resolutions: [TargetResolution]
    public var animated: Bool
    public var allowArrivals: Bool
    public var cause: TransactionCause

    public init(rows: PositionRows, window: WindowEdges = .whole, lines: Lines? = nil,
                intents: [Intent] = [], resolutions: [TargetResolution] = [], animated: Bool = true,
                allowArrivals: Bool = true, cause: TransactionCause = .history) {
        self.rows = rows
        self.window = window
        self.lines = lines
        self.intents = intents
        self.resolutions = resolutions
        self.animated = animated
        self.allowArrivals = allowArrivals
        self.cause = cause
    }
}

public struct WindowEdges: Hashable, Codable {
    public var containsOldest: Bool
    public var containsNewest: Bool

    public init(containsOldest: Bool, containsNewest: Bool) {
        self.containsOldest = containsOldest
        self.containsNewest = containsNewest
    }

    public static let whole = WindowEdges(containsOldest: true, containsNewest: true)
}

public enum TargetResolution: Hashable {
    case found(IntentId, RowKey, FocusRect?)
    case quoteMissing(IntentId, RowKey)
    case missing(IntentId)
}

public enum TransactionCause: UInt8, Hashable {
    case history
    case opening
    case remainder
    case pageOlder
    case pageNewer
    case theme
    case width
    case scale
    case insets
    case loading
    case send
}

public enum MotionCurve: Hashable, Codable {
    case easeOut(duration: Double)
    case bezier(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double)
    case spring(mass: Double, stiffness: Double, damping: Double, duration: Double, delay: Double)

    public static let rows = MotionCurve.easeOut(duration: 0.2)
    public static let navigation = navigation(duration: 0.35)

    public static func navigation(duration: Double) -> MotionCurve {
        .bezier(x1: 0.5, y1: Double(Float(1.0) + Float(0.4) / Float(3.0)), x2: 1, y2: 1, duration: duration)
    }

    public var duration: Double {
        switch self {
        case .easeOut(let d), .bezier(_, _, _, _, let d):
            return d
        case .spring(_, _, _, let d, let delay):
            return d + delay
        }
    }
}
