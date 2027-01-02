import Foundation
import TelegramCore
import TelegramRust

public struct InstantPageTableSides: OptionSet {
    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let top = InstantPageTableSides(rawValue: 1 << 0)
    public static let left = InstantPageTableSides(rawValue: 1 << 1)
    public static let right = InstantPageTableSides(rawValue: 1 << 2)
    public static let bottom = InstantPageTableSides(rawValue: 1 << 3)
}

package struct InstantPageTablePlacement {
    package let rows: Range<Int>
    package let columns: Range<Int>
}

package final class InstantPagePlacedTable {
    package let handle: UInt64
    package let columnCount: Int
    package let cells: [InstantPageTablePlacement]

    package init?(_ rows: [InstantPageTableRow]) {
        let cellCount = rows.reduce(0) { $0 + $1.cells.count }
        var input: [Int32] = []
        input.reserveCapacity(1 + rows.count + cellCount * 2)
        input.append(Int32(rows.count))
        for row in rows { input.append(Int32(row.cells.count)) }
        for row in rows {
            for cell in row.cells {
                input.append(cell.colspan)
                input.append(cell.rowspan)
            }
        }
        let answer = telegram_page_table_place(0, input, input.count * 4)
        guard answer.state == TELEGRAM_RUST_DONE else { return nil }
        var placed: [InstantPageTablePlacement] = []
        if cellCount > 0 {
            var raw = [UInt32](repeating: 0, count: cellCount * 4)
            var empty: UInt8 = 0
            guard telegram_page_table_cells(answer.id, &empty, 0, &raw, raw.count * 4) == TELEGRAM_RUST_DONE else {
                _ = loom_bridge_free(answer.id)
                return nil
            }
            placed.reserveCapacity(cellCount)
            for i in 0 ..< cellCount {
                let b = i * 4
                placed.append(InstantPageTablePlacement(
                    rows: Int(raw[b]) ..< Int(raw[b + 1]),
                    columns: Int(raw[b + 2]) ..< Int(raw[b + 3])
                ))
            }
        }
        self.handle = answer.id
        self.columnCount = answer.length
        self.cells = placed
    }

    deinit {
        _ = loom_bridge_free(handle)
    }

    package func spanWidth(_ input: [Double], widthsStart: Int, columns: Range<Int>) -> CGFloat {
        let end = min(columns.upperBound, columnCount)
        guard columns.lowerBound < end else { return 0.0 }
        var total: CGFloat = 0.0
        for i in columns.lowerBound ..< end { total += CGFloat(input[widthsStart + i]) }
        return total
    }

    package func layout(_ input: [Double], fieldsPerCell: Int) -> [Double]? {
        var out = [Double](repeating: 0.0, count: 1 + cells.count * fieldsPerCell)
        guard telegram_page_table_layout(handle, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return nil
        }
        return out
    }
}
