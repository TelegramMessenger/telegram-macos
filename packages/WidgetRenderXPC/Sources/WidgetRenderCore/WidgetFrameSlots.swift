import WidgetRenderContract

public struct WidgetFrameSlots {
    private var frames: [Int?] = []
    private var number = 0
    private var shown: Int?
    private var sent: Set<Int> = []

    public private(set) var pending = true
    public private(set) var skipped = 0
    public var rendered: Int { number }

    public enum Decision: Equatable {
        case unchanged
        case blocked
        case draw(Int)
    }

    public init() {}

    public mutating func invalidate() { pending = true }

    public mutating func decide(changed: Bool, available slot: Int?) -> Decision {
        guard changed || pending else { return .unchanged }
        pending = true
        guard let slot else {
            skipped += 1
            return .blocked
        }
        return .draw(slot)
    }

    public var count: Int {
        return frames.count
    }

    public var canGrow: Bool {
        return !frames.isEmpty && frames.count < WidgetRenderLimits.slots
    }

    public mutating func reset(count: Int) {
        frames = Array(repeating: nil, count: count)
        pending = true
        shown = nil
        sent.removeAll()
    }

    public mutating func grow() -> Int? {
        guard canGrow else {
            return nil
        }
        frames.append(nil)
        return frames.count - 1
    }

    public mutating func trimToShown() -> Int? {
        guard let kept = shown, frames.count > 1, sent.isEmpty else {
            return nil
        }
        frames = [frames[kept]]
        shown = 0
        return kept
    }

    public func free(isInUse: (Int) -> Bool) -> Int? {
        return frames.indices.first { index in
            index != shown && !sent.contains(index) && !isInUse(index)
        }
    }

    public mutating func send(_ slot: Int) -> Int {
        pending = false
        number += 1
        frames[slot] = number
        sent.insert(slot)
        return number
    }

    @discardableResult
    public mutating func acknowledge(_ frame: Int) -> Bool {
        guard let slot = sent.first(where: { frames[$0] == frame }) else {
            return false
        }
        shown = slot
        sent = sent.filter { (frames[$0] ?? 0) > frame }
        return true
    }
}
