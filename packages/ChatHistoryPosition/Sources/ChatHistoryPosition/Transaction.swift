import Foundation

public struct PositionTransaction {
    public var ops: [RowOp]
    public var window: WindowEdges?
    public var lines: Lines?
    public var linesCurve: MotionCurve?
    public var intents: [Intent]
    public var resolutions: [TargetResolution]
    public var animation: TransactionAnimation
    public var cause: TransactionCause
    public var reset: ResetKind?

    public init(ops: [RowOp] = [], window: WindowEdges? = nil, lines: Lines? = nil, linesCurve: MotionCurve? = nil,
                intents: [Intent] = [], resolutions: [TargetResolution] = [], animation: TransactionAnimation = .structural,
                cause: TransactionCause = .history, reset: ResetKind? = nil) {
        self.ops = ops
        self.window = window
        self.lines = lines
        self.linesCurve = linesCurve
        self.intents = intents
        self.resolutions = resolutions
        self.animation = animation
        self.cause = cause
        self.reset = reset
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

public enum RowOp: Hashable {
    case insert([RowSpec], at: InsertPoint)
    case delete([RowKey])
    case deleteRun(first: RowKey, count: Int)
    case update(RowKey, heightPx: Px, location: ChangeLocation, byUser: Bool)
    case rename(RowKey, to: RowKey)
    case regroup([RowKey], into: RowSpec, location: ChangeLocation)
    case replaceWindow([RowSpec])
    case setFlags(RowKey, RowFlags)
    case move(RowKey, to: InsertPoint, order: HistoryOrder? = nil)
}

public enum InsertPoint: Hashable {
    case start
    case end
    case index(Int)
    case after(RowKey)
    case before(RowKey)
}

public enum TargetResolution: Hashable {
    case found(IntentId, RowKey, FocusRect?)
    case quoteMissing(IntentId, RowKey)
    case missing(IntentId)
}

public enum TransactionAnimation: Hashable {
    case structural
    case instant
    case curve(MotionCurve)
}

public enum TransactionCause: UInt8, Hashable {
    case history
    case opening
    case remainder
    case pageOlder
    case pageNewer
    case fillHole
    case theme
    case width
    case scale
    case insets
    case loading
    case send
}

public enum ResetKind: UInt8, Hashable {
    case chat
    case relocation
    case relocationKeepingRows
}

public enum MotionCurve: Hashable, Codable {
    case easeOut(duration: Double)
    case bezier(x1: Double, y1: Double, x2: Double, y2: Double, duration: Double)
    case spring(mass: Double, stiffness: Double, damping: Double, duration: Double, delay: Double)

    public static let rows = MotionCurve.easeOut(duration: 0.2)
    public static let navigation = MotionCurve.bezier(x1: 0.5, y1: Double(Float(1.0) + Float(0.4) / Float(3.0)), x2: 1, y2: 1, duration: 0.35)

    public var duration: Double {
        switch self {
        case .easeOut(let d), .bezier(_, _, _, _, let d):
            return d
        case .spring(_, _, _, let d, let delay):
            return d + delay
        }
    }
}
