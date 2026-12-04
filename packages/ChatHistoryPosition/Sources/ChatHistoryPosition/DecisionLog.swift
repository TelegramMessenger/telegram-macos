import Foundation

public struct DecisionLogEntry: Hashable {
    public var sequence: UInt64
    public var frame: Int64
    public var input: String
    public var governing: String
    public var modeBefore: ModeSummary
    public var modeAfter: ModeSummary
    public var offsetBeforePx: Px
    public var offsetAfterPx: Px
    public var navigation: String
    public var notes: String

    public init(sequence: UInt64, frame: Int64, input: String, governing: String, modeBefore: ModeSummary, modeAfter: ModeSummary,
                offsetBeforePx: Px, offsetAfterPx: Px, navigation: String, notes: String) {
        self.sequence = sequence
        self.frame = frame
        self.input = input
        self.governing = governing
        self.modeBefore = modeBefore
        self.modeAfter = modeAfter
        self.offsetBeforePx = offsetBeforePx
        self.offsetAfterPx = offsetAfterPx
        self.navigation = navigation
        self.notes = notes
    }
}

public struct DecisionLog {
    public let capacity: Int
    public let describes: Bool
    private var ring: [DecisionLogEntry] = []
    private var next = 0

    public init(capacity: Int, describes: Bool) {
        self.capacity = max(1, capacity)
        self.describes = describes
    }

    public var entries: [DecisionLogEntry] {
        guard ring.count == capacity else { return ring }
        return Array(ring[next...] + ring[..<next])
    }

    mutating func append(_ entry: DecisionLogEntry) {
        if ring.count < capacity {
            ring.append(entry)
        } else {
            ring[next] = entry
            next = (next + 1) % capacity
        }
    }

    mutating func removeAll() {
        ring.removeAll(keepingCapacity: true)
        next = 0
    }

    public func dump(last count: Int) -> String {
        entries.suffix(max(0, count)).map { entry in
            "#\(entry.sequence) f\(entry.frame) \(entry.input) [\(entry.governing)] \(entry.modeBefore.kind)->\(entry.modeAfter.kind) w \(entry.offsetBeforePx)->\(entry.offsetAfterPx) \(entry.navigation) \(entry.notes)"
        }.joined(separator: "\n")
    }
}
