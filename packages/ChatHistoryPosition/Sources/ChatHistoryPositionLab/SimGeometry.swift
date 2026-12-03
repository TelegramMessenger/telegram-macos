import Foundation
import ChatHistoryPosition

struct SimRow: Hashable {
    var key: RowKey
    var heightPx: Px
    var flags: RowFlags
    var order: HistoryOrder
    var inner: SimInner
}

struct SimGeometrySnapshot {
    let tops: [Px]
    let positions: [RowKey: Int]
    let rows: [SimRow]

    func frame(of key: RowKey) -> (top: Px, height: Px)? {
        positions[key].map { (tops[$0], rows[$0].heightPx) }
    }
}

final class SimGeometry {
    private(set) var rows: [SimRow] = []
    private var tops: [Px] = [0]
    private var positions: [RowKey: Int] = [:]
    private var stale = false

    var count: Int { rows.count }

    var totalPx: Px {
        refresh()
        return tops[rows.count]
    }

    var keys: [RowKey] { rows.map { $0.key } }

    func index(of key: RowKey) -> Int? {
        refresh()
        return positions[key]
    }

    func contains(_ key: RowKey) -> Bool {
        index(of: key) != nil
    }

    func row(_ index: Int) -> SimRow {
        rows[index]
    }

    func row(of key: RowKey) -> SimRow? {
        index(of: key).map { rows[$0] }
    }

    func topPx(_ index: Int) -> Px {
        refresh()
        return tops[index]
    }

    func topPx(of key: RowKey) -> Px? {
        index(of: key).map { topPx($0) }
    }

    func bottomPx(_ index: Int) -> Px {
        refresh()
        return tops[index + 1]
    }

    func indices(overlapping low: Double, _ high: Double) -> Range<Int> {
        refresh()
        guard !rows.isEmpty, high > low else { return 0..<0 }
        var lo = 0
        var hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(tops[mid + 1]) <= low { lo = mid + 1 } else { hi = mid }
        }
        let first = lo
        lo = first
        hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(tops[mid]) < high { lo = mid + 1 } else { hi = mid }
        }
        return first..<max(first, lo)
    }

    func indexContaining(_ y: Px) -> Int? {
        refresh()
        guard !rows.isEmpty else { return nil }
        let range = indices(overlapping: Double(y), Double(y) + 0.5)
        for i in range where rows[i].heightPx > 0 && tops[i] <= y && y < tops[i + 1] {
            return i
        }
        return nil
    }

    func snapshot() -> SimGeometrySnapshot {
        refresh()
        return SimGeometrySnapshot(tops: tops, positions: positions, rows: rows)
    }

    func lastPinTargetIndex() -> Int? {
        rows.lastIndex { !$0.flags.contains(.sponsored) }
    }

    func replaceAll(_ newRows: [SimRow]) {
        rows = newRows
        stale = true
    }

    func insert(_ newRows: [SimRow], at index: Int) {
        rows.insert(contentsOf: newRows, at: min(max(index, 0), rows.count))
        stale = true
    }

    @discardableResult
    func remove(at index: Int) -> SimRow {
        stale = true
        return rows.remove(at: index)
    }

    func set(_ row: SimRow, at index: Int) {
        rows[index] = row
        stale = true
    }

    private func refresh() {
        guard stale || tops.count != rows.count + 1 else { return }
        stale = false
        tops = [Px](repeating: 0, count: rows.count + 1)
        positions.removeAll(keepingCapacity: true)
        var y: Px = 0
        for (i, row) in rows.enumerated() {
            tops[i] = y
            y += row.heightPx
            positions[row.key] = i
        }
        tops[rows.count] = y
    }
}
