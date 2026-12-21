import Foundation
@testable import ChatHistoryPosition

struct ReferenceGeometry {
    private(set) var rows: [RowSpec] = []
    private var derived = Derived()
    private final class Derived { var layout: FixtureGeometryLayout? }

    var count: Int { rows.count }
    var totalPx: Px { layout.tops[count] }
    func contains(_ key: RowKey) -> Bool { index(of: key) != nil }
    func index(of key: RowKey) -> Int? { layout.positions[key] }
    func topPx(of key: RowKey) -> Px? { index(of: key).map { layout.tops[$0] } }
    func heightPx(of key: RowKey) -> Px? { index(of: key).map { rows[$0].heightPx } }
    func first() -> RowHit? { row(atIndex: 0) }
    func last() -> RowHit? { row(atIndex: count - 1) }
    func row(of key: RowKey) -> RowHit? { index(of: key).flatMap(row(atIndex:)) }
    func allRows() -> [RowHit] { rows.indices.compactMap(row(atIndex:)) }
    func lowerBound(order: HistoryOrder) -> RowHit? { rows.firstIndex { $0.order >= order }.flatMap(row(atIndex:)) }

    func row(atIndex i: Int) -> RowHit? {
        guard rows.indices.contains(i) else { return nil }
        let row = rows[i]
        return RowHit(key: row.key, index: i, topPx: layout.tops[i], heightPx: row.heightPx, flags: row.flags, order: row.order)
    }

    func row(at y: Px) -> RowHit? {
        let tops = layout.tops
        guard y >= 0, !rows.isEmpty else { return nil }
        var last = -1, lo = 0, hi = rows.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if tops[mid] <= y { last = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard last >= 0, y < tops[last] + rows[last].heightPx else { return nil }
        return row(atIndex: last)
    }

    func firstReadingAnchor(atOrBelow y: Px, scanLimit: Int) -> RowHit? {
        guard scanLimit > 0, let start = y < 0 ? 0 : row(at: y)?.index else { return nil }
        return rows.indices.dropFirst(start).prefix(scanLimit).first { rows[$0].heightPx > 0 && rows[$0].flags.isDisjoint(with: .readingExcluded) }.flatMap(row(atIndex:))
    }

    func lastPinTarget(scanLimit: Int) -> RowHit? {
        guard scanLimit > 0 else { return nil }
        return rows.indices.reversed().prefix(scanLimit).first { !rows[$0].flags.contains(.sponsored) }.flatMap(row(atIndex:))
    }

    @discardableResult
    mutating func insert(_ input: [RowSpec], at index: Int) -> Int {
        var seen = Set(rows.map(\.key))
        let accepted = input.filter { seen.insert($0.key).inserted }
        rows.insert(contentsOf: accepted, at: min(max(index, 0), count))
        derived = Derived()
        return accepted.count
    }

    mutating func remove(at indices: Range<Int>) {
        let lower = min(max(indices.lowerBound, 0), count)
        rows.removeSubrange(lower..<min(max(indices.upperBound, lower), count))
        derived = Derived()
    }

    @discardableResult
    mutating func remove(_ key: RowKey) -> RowHit? {
        guard let row = row(of: key) else { return nil }
        remove(at: row.index..<(row.index + 1))
        return row
    }

    mutating func setHeight(_ key: RowKey, _ heightPx: Px) {
        if let i = index(of: key) { rows[i].heightPx = heightPx; derived = Derived() }
    }

    mutating func setFlags(_ key: RowKey, _ newFlags: RowFlags) { if let i = index(of: key) { rows[i].flags = newFlags } }
    mutating func setOrder(_ key: RowKey, _ order: HistoryOrder) { if let i = index(of: key) { rows[i].order = order } }

    @discardableResult
    mutating func rename(_ key: RowKey, to newKey: RowKey) -> Bool {
        if key == newKey { return contains(key) }
        guard let i = index(of: key), !contains(newKey) else { return false }
        rows[i].key = newKey
        derived = Derived()
        return true
    }

    mutating func move(_ key: RowKey, toIndex: Int) {
        guard let i = index(of: key) else { return }
        let row = rows.remove(at: i)
        rows.insert(row, at: min(max(toIndex, 0), count))
        derived = Derived()
    }

    mutating func replaceAll(_ input: [RowSpec]) { rows.removeAll(); insert(input, at: 0) }

    mutating func rescale(from old: PixelScale, to new: PixelScale) {
        for i in rows.indices {
            rows[i].heightPx = Px((Double(rows[i].heightPx) * Double(new.factor) / Double(old.factor)).rounded(.toNearestOrAwayFromZero))
        }
        derived = Derived()
    }

    private var layout: FixtureGeometryLayout {
        if let layout = derived.layout { return layout }
        let layout = FixtureGeometryLayout(rows)
        derived.layout = layout
        return layout
    }
}
