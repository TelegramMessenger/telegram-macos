import Foundation
import ChatHistoryPosition

struct SimGeometrySnapshot {
    let tops: [Px]
    let positions: [RowKey: Int]
    let rows: [RowSpec]

    func frame(of key: RowKey) -> (top: Px, height: Px)? {
        positions[key].map { (tops[$0], rows[$0].heightPx) }
    }

    init(_ rows: [RowSpec]) {
        self.rows = rows
        var tops = [Px](repeating: 0, count: rows.count + 1)
        var positions = [RowKey: Int](minimumCapacity: rows.count)
        for (index, row) in rows.enumerated() {
            tops[index + 1] = tops[index] + row.heightPx
            positions[row.key] = index
        }
        self.tops = tops
        self.positions = positions
    }
}

final class SimGeometry {
    private(set) var rows: [RowSpec] = [] { didSet { cachedLayout = nil } }
    private var cachedLayout: SimGeometrySnapshot?

    var count: Int { rows.count }
    var totalPx: Px { layout.tops[count] }
    var keys: [RowKey] { rows.map(\.key) }

    func index(of key: RowKey) -> Int? { layout.positions[key] }
    func row(_ index: Int) -> RowSpec { rows[index] }
    func row(of key: RowKey) -> RowSpec? { index(of: key).map { rows[$0] } }
    func topPx(_ index: Int) -> Px { layout.tops[index] }
    func topPx(of key: RowKey) -> Px? { index(of: key).map(topPx) }
    func bottomPx(_ index: Int) -> Px { topPx(index + 1) }

    private var layout: SimGeometrySnapshot {
        if let cachedLayout { return cachedLayout }
        let layout = SimGeometrySnapshot(rows)
        cachedLayout = layout
        return layout
    }

    func indices(overlapping low: Double, _ high: Double) -> Range<Int> {
        let tops = layout.tops
        guard !rows.isEmpty, high > low else { return 0..<0 }
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(tops[mid + 1]) <= low { lo = mid + 1 } else { hi = mid }
        }
        let first = lo
        hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Double(tops[mid]) < high { lo = mid + 1 } else { hi = mid }
        }
        return first..<max(first, lo)
    }

    func indexContaining(_ y: Px) -> Int? {
        let tops = layout.tops
        return indices(overlapping: Double(y), Double(y) + 0.5).first { rows[$0].heightPx > 0 && tops[$0] <= y && y < tops[$0 + 1] }
    }

    func snapshot() -> SimGeometrySnapshot { layout }
    func lastPinTargetIndex() -> Int? { rows.lastIndex { !$0.flags.contains(.sponsored) } }
    func replaceAll(_ newRows: [RowSpec]) { rows = newRows }
    func insert(_ newRows: [RowSpec], at index: Int) { rows.insert(contentsOf: newRows, at: min(max(index, 0), rows.count)) }
    @discardableResult func remove(at index: Int) -> RowSpec { rows.remove(at: index) }
    func set(_ row: RowSpec, at index: Int) { rows[index] = row }
}
