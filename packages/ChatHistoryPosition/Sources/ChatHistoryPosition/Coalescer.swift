import Foundation

public struct TransactionCoalescer {
    private var queued: [PositionTransaction] = []

    public init() {}

    public var isEmpty: Bool { queued.isEmpty }

    public mutating func append(_ transaction: PositionTransaction) {
        if transaction.reset != nil && transaction.reset != .relocationKeepingRows {
            queued.removeAll(keepingCapacity: true)
        }
        queued.append(transaction)
    }

    public mutating func drain() -> PositionTransaction? {
        guard !queued.isEmpty else { return nil }
        defer { queued.removeAll(keepingCapacity: true) }
        if queued.count == 1 { return queued[0] }
        return TransactionCoalescer.merge(queued)
    }

    public static func merge(_ parts: [PositionTransaction]) -> PositionTransaction {
        var merged = PositionTransaction()
        let carriesOps = parts.contains { !$0.ops.isEmpty }
        var allInstant = true
        var firstCurve: TransactionAnimation?
        var cause: TransactionCause?
        for part in parts {
            if let reset = part.reset {
                if reset == .relocationKeepingRows {
                    if merged.reset == nil { merged.reset = reset }
                } else {
                    merged = PositionTransaction(reset: reset)
                    allInstant = true
                    firstCurve = nil
                    cause = nil
                }
            }
            merged.ops.append(contentsOf: part.ops)
            merged.intents.append(contentsOf: part.intents)
            merged.resolutions.append(contentsOf: part.resolutions)
            if let window = part.window { merged.window = window }
            if let lines = part.lines {
                merged.lines = lines
                merged.linesCurve = part.linesCurve
            } else if let curve = part.linesCurve {
                merged.linesCurve = curve
            }
            if part.animation != .instant {
                allInstant = false
                if firstCurve == nil, case .curve = part.animation { firstCurve = part.animation }
            }
            if part.cause == .loading && carriesOps { continue }
            if part.cause == .scale {
                cause = .scale
            } else if cause == nil || cause == .history || cause == .loading {
                cause = part.cause
            }
        }
        merged.animation = allInstant ? .instant : (firstCurve ?? .structural)
        merged.cause = cause ?? .history
        return merged
    }
}
