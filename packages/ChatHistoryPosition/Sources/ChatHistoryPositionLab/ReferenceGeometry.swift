import Foundation
import ChatHistoryPosition

public struct ReferenceRow: Hashable {
    public var index: Int
    public var key: RowKey
    public var topPx: Px
    public var heightPx: Px
    public var flags: RowFlags
    public var order: HistoryOrder

    public var bottomPx: Px { topPx + heightPx }
}

public struct ReferenceGeometry {
    public private(set) var keys: [RowKey] = []
    public private(set) var heights: [Px] = []
    public private(set) var flags: [RowFlags] = []
    public private(set) var orders: [HistoryOrder] = []
    private var derived = Derived()

    private final class Derived {
        var tops: [Px]?
        var positions: [RowKey: Int]?
    }

    public init() {}

    public var count: Int { keys.count }

    public var totalPx: Px { heights.reduce(0, +) }

    public func contains(_ key: RowKey) -> Bool {
        positions()[key] != nil
    }

    public func index(of key: RowKey) -> Int? {
        positions()[key]
    }

    public func topPx(of key: RowKey) -> Px? {
        index(of: key).map { tops()[$0] }
    }

    public func heightPx(of key: RowKey) -> Px? {
        index(of: key).map { heights[$0] }
    }

    public func row(atIndex i: Int) -> ReferenceRow? {
        guard i >= 0, i < keys.count else { return nil }
        return ReferenceRow(index: i, key: keys[i], topPx: tops()[i], heightPx: heights[i], flags: flags[i], order: orders[i])
    }

    public func row(of key: RowKey) -> ReferenceRow? {
        index(of: key).flatMap { row(atIndex: $0) }
    }

    public func row(at y: Px) -> ReferenceRow? {
        let tops = tops()
        guard y >= 0, !keys.isEmpty else { return nil }
        var lastStartingAtOrAbove = -1
        var lo = 0
        var hi = keys.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if tops[mid] <= y {
                lastStartingAtOrAbove = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        guard lastStartingAtOrAbove >= 0, y < tops[lastStartingAtOrAbove] + heights[lastStartingAtOrAbove] else { return nil }
        return row(atIndex: lastStartingAtOrAbove)
    }

    public func first() -> ReferenceRow? {
        row(atIndex: 0)
    }

    public func last() -> ReferenceRow? {
        row(atIndex: keys.count - 1)
    }

    public func next(after row: ReferenceRow) -> ReferenceRow? {
        self.row(atIndex: row.index + 1)
    }

    public func previous(before row: ReferenceRow) -> ReferenceRow? {
        self.row(atIndex: row.index - 1)
    }

    public func lowerBound(order: HistoryOrder) -> ReferenceRow? {
        for i in 0..<keys.count where orders[i] >= order {
            return row(atIndex: i)
        }
        return nil
    }

    public func firstReadingAnchor(atOrBelow y: Px, scanLimit: Int) -> ReferenceRow? {
        let start: Int?
        if y < 0 {
            start = keys.isEmpty ? nil : 0
        } else {
            start = row(at: y)?.index
        }
        guard let first = start else { return nil }
        var i = first
        var examined = 0
        while i < keys.count, examined < scanLimit {
            if heights[i] > 0, flags[i].isDisjoint(with: .readingExcluded) {
                return row(atIndex: i)
            }
            examined += 1
            i += 1
        }
        return nil
    }

    public func lastPinTarget(scanLimit: Int) -> ReferenceRow? {
        var i = keys.count - 1
        var examined = 0
        while i >= 0, examined < scanLimit {
            if !flags[i].contains(.sponsored) {
                return row(atIndex: i)
            }
            examined += 1
            i -= 1
        }
        return nil
    }

    @discardableResult
    public mutating func insert(_ rows: [RowSpec], at index: Int) -> Int {
        var seen = Set(keys)
        var accepted: [RowSpec] = []
        for spec in rows where !seen.contains(spec.key) {
            seen.insert(spec.key)
            accepted.append(spec)
        }
        let at = min(max(index, 0), keys.count)
        keys.insert(contentsOf: accepted.map { $0.key }, at: at)
        heights.insert(contentsOf: accepted.map { ReferenceGeometry.stored($0.heightPx) }, at: at)
        flags.insert(contentsOf: accepted.map { $0.flags }, at: at)
        orders.insert(contentsOf: accepted.map { $0.order }, at: at)
        invalidate()
        return accepted.count
    }

    public mutating func remove(at indices: Range<Int>) {
        let lower = min(max(indices.lowerBound, 0), keys.count)
        let upper = min(max(indices.upperBound, lower), keys.count)
        keys.removeSubrange(lower..<upper)
        heights.removeSubrange(lower..<upper)
        flags.removeSubrange(lower..<upper)
        orders.removeSubrange(lower..<upper)
        invalidate()
    }

    @discardableResult
    public mutating func remove(_ key: RowKey) -> ReferenceRow? {
        guard let row = row(of: key) else { return nil }
        remove(at: row.index..<(row.index + 1))
        return row
    }

    public mutating func setHeight(_ key: RowKey, _ heightPx: Px) {
        guard let i = index(of: key) else { return }
        heights[i] = ReferenceGeometry.stored(heightPx)
        invalidate()
    }

    public mutating func setFlags(_ key: RowKey, _ newFlags: RowFlags) {
        guard let i = index(of: key) else { return }
        flags[i] = newFlags
    }

    public mutating func setOrder(_ key: RowKey, _ order: HistoryOrder) {
        guard let i = index(of: key) else { return }
        orders[i] = order
    }

    @discardableResult
    public mutating func rename(_ key: RowKey, to newKey: RowKey) -> Bool {
        if key == newKey { return contains(key) }
        guard let i = index(of: key), !contains(newKey) else { return false }
        keys[i] = newKey
        invalidate()
        return true
    }

    public mutating func move(_ key: RowKey, toIndex: Int) {
        guard let row = remove(key) else { return }
        insert([RowSpec(key: row.key, heightPx: row.heightPx, flags: row.flags, order: row.order)], at: toIndex)
    }

    public mutating func replaceAll(_ rows: [RowSpec]) {
        keys = []
        heights = []
        flags = []
        orders = []
        invalidate()
        insert(rows, at: 0)
    }

    public mutating func rescale(from old: PixelScale, to new: PixelScale) {
        heights = heights.map { h in
            ReferenceGeometry.stored(Px((Double(h) * Double(new.factor) / Double(old.factor)).rounded(.toNearestOrAwayFromZero)))
        }
        invalidate()
    }

    private static func stored(_ heightPx: Px) -> Px {
        heightPx < 0 ? 0 : (heightPx > RowSpec.maxHeightPx ? RowSpec.maxHeightPx : heightPx)
    }

    public func allRows() -> [ReferenceRow] {
        (0..<keys.count).compactMap { row(atIndex: $0) }
    }

    private mutating func invalidate() {
        derived = Derived()
    }

    private func tops() -> [Px] {
        if let tops = derived.tops { return tops }
        var result: [Px] = []
        result.reserveCapacity(heights.count)
        var y: Px = 0
        for h in heights {
            result.append(y)
            y += h
        }
        derived.tops = result
        return result
    }

    private func positions() -> [RowKey: Int] {
        if let positions = derived.positions { return positions }
        var result: [RowKey: Int] = [:]
        result.reserveCapacity(keys.count)
        for (i, key) in keys.enumerated() {
            result[key] = i
        }
        derived.positions = result
        return result
    }
}
