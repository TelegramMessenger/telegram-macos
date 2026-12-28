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

package struct InstantPageTableColumns {
    private var rowSpans: [Int: [Range<Int>]] = [:]

    package init() {}

    package mutating func place(_ cell: InstantPageTableCell, in row: Int, nextColumn: inout Int) -> Range<Int> {
        if let spans = rowSpans[row] {
            for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) where span.lowerBound == nextColumn {
                nextColumn = span.upperBound
            }
        }
        let span = nextColumn ..< nextColumn + max(1, Int(clamping: cell.colspan))
        if cell.rowspan > 1 {
            for coveredRow in row ..< row + Int(cell.rowspan) {
                rowSpans[coveredRow, default: []].append(span)
            }
        }
        nextColumn = span.upperBound
        return span
    }
}

package enum InstantPageTableRowMode {
    case reader, richMessage
}

package struct InstantPageTablePlacement {
    package let rows: Range<Int>
    package let columns: Range<Int>
}

package struct InstantPageTableFrame {
    package let cell: Int
    package let frame: CGRect
}

package struct InstantPageReaderFrame {
    package let cell: Int
    package let frame: CGRect
    package let textWidth: CGFloat
    package let textY: CGFloat
    package let lineHeight: CGFloat
    package let baselineShift: CGFloat
}

package final class InstantPagePlacedTable {
    private let handle: UInt64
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

    package func spanWidth(_ widths: [CGFloat], columns: Range<Int>) -> CGFloat {
        let end = min(columns.upperBound, widths.count)
        guard columns.lowerBound < end else { return 0.0 }
        var total: CGFloat = 0.0
        for i in columns.lowerBound ..< end { total += widths[i] }
        return total
    }

    package func readerColumnWidths(
        cells single: [(Int, CGFloat, CGFloat)],
        spans: [(Range<Int>, CGFloat, CGFloat)],
        boundingWidth: CGFloat,
        borderWidth: CGFloat
    ) -> (columns: [CGFloat], totalWidth: CGFloat)? {
        var input: [Double] = [Double(columnCount), Double(boundingWidth), Double(borderWidth), Double(single.count), Double(spans.count)]
        input.reserveCapacity(5 + single.count * 3 + spans.count * 4)
        for (col, minimum, preferred) in single {
            input.append(Double(col)); input.append(Double(minimum)); input.append(Double(preferred))
        }
        for (range, minimum, preferred) in spans {
            input.append(Double(range.lowerBound)); input.append(Double(range.upperBound))
            input.append(Double(minimum)); input.append(Double(preferred))
        }
        var out = [Double](repeating: 0.0, count: 1 + columnCount)
        guard telegram_page_table_column_widths(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return nil
        }
        return ((0 ..< columnCount).map { CGFloat(out[1 + $0]) }, CGFloat(out[0]))
    }

    package func layout(
        columnWidths: [CGFloat],
        heights: [Double],
        borderWidth: CGFloat,
        mode: InstantPageTableRowMode
    ) -> (height: CGFloat, frames: [InstantPageTableFrame])? {
        var input: [Double] = [mode == .reader ? 0.0 : 1.0, Double(borderWidth), Double(columnWidths.count)]
        input.reserveCapacity(3 + columnWidths.count + heights.count)
        for w in columnWidths { input.append(Double(w)) }
        input.append(contentsOf: heights)
        var out = [Double](repeating: 0.0, count: 1 + cells.count * 5)
        guard telegram_page_table_layout(handle, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return nil
        }
        var frames: [InstantPageTableFrame] = []
        frames.reserveCapacity(cells.count)
        for i in 0 ..< cells.count {
            let b = 1 + i * 5
            frames.append(InstantPageTableFrame(
                cell: Int(out[b]),
                frame: CGRect(x: out[b + 1], y: out[b + 2], width: out[b + 3], height: out[b + 4])
            ))
        }
        return (CGFloat(out[0]), frames)
    }

    package func layoutReader(
        columnWidths: [CGFloat],
        borderWidth: CGFloat,
        totalWidth: CGFloat,
        rtl: Bool,
        specs: [Double],
        images: [Double]
    ) -> (height: CGFloat, frames: [InstantPageReaderFrame])? {
        var input: [Double] = [2.0, Double(borderWidth), Double(columnWidths.count), Double(totalWidth), rtl ? 1.0 : 0.0]
        input.reserveCapacity(5 + columnWidths.count + specs.count + images.count)
        for w in columnWidths { input.append(Double(w)) }
        input.append(contentsOf: specs)
        input.append(contentsOf: images)
        var out = [Double](repeating: 0.0, count: 1 + cells.count * 9)
        guard telegram_page_table_layout(handle, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else {
            return nil
        }
        var frames: [InstantPageReaderFrame] = []
        frames.reserveCapacity(cells.count)
        for i in 0 ..< cells.count {
            let b = 1 + i * 9
            frames.append(InstantPageReaderFrame(
                cell: Int(out[b]),
                frame: CGRect(x: out[b + 1], y: out[b + 2], width: out[b + 3], height: out[b + 4]),
                textWidth: CGFloat(out[b + 5]),
                textY: CGFloat(out[b + 6]),
                lineHeight: CGFloat(out[b + 7]),
                baselineShift: CGFloat(out[b + 8])
            ))
        }
        return (CGFloat(out[0]), frames)
    }
}

package func layoutInstantPageTableRows<Cell>(
    _ rows: [InstantPageTableRow],
    columnWidths: [CGFloat],
    borderWidth: CGFloat,
    mode: InstantPageTableRowMode,
    makeCell: (InstantPageTableCell, Int, Int, CGRect) -> (cell: Cell, height: CGFloat?),
    finalize: (Cell, CGFloat) -> Void
) -> CGFloat {
    guard let placed = InstantPagePlacedTable(rows) else { return borderWidth }
    var pending: [Cell] = []
    pending.reserveCapacity(placed.cells.count)
    var heights: [Double] = []
    heights.reserveCapacity(placed.cells.count)
    var y = borderWidth / 2.0
    var index = 0
    for (rowIndex, row) in rows.enumerated() {
        var rowHeight: CGFloat = 0.0
        var hasContent = false
        for cell in row.cells {
            let p = placed.cells[index]
            index += 1
            let x = borderWidth / 2.0 + placed.spanWidth(columnWidths, columns: 0 ..< p.columns.lowerBound)
            let w = placed.spanWidth(columnWidths, columns: p.columns)
            let made = makeCell(cell, rowIndex, p.columns.lowerBound, CGRect(x: x, y: y, width: w, height: 20.0))
            pending.append(made.cell)
            heights.append(made.height.map(Double.init) ?? .nan)
            if let h = made.height {
                hasContent = true
                if p.rows.count == 1 { rowHeight = max(rowHeight, h) }
            }
        }
        if hasContent { y += rowHeight }
    }
    guard let laid = placed.layout(columnWidths: columnWidths, heights: heights, borderWidth: borderWidth, mode: mode) else {
        return borderWidth
    }
    for frame in laid.frames { finalize(pending[frame.cell], frame.frame.height) }
    return laid.height
}

func maxTableColumnCount(_ rows: [InstantPageTableRow]) -> Int {
    rows.reduce(0) { Swift.max($0, $1.cells.count) }
}

func clampedTableSpan(_ value: Int32, max upperBound: Int) -> Int32 {
    value <= 1 ? 1 : Int32(Swift.min(Int(value), Swift.max(upperBound, 1)))
}

package func tableRowsWithClampedSpans(_ rows: [InstantPageTableRow]) -> [InstantPageTableRow] {
    let columnBound = maxTableColumnCount(rows)
    return rows.enumerated().map { index, row in
        InstantPageTableRow(cells: row.cells.map { cell in
            let colspan = clampedTableSpan(cell.colspan, max: columnBound)
            let rowspan = clampedTableSpan(cell.rowspan, max: rows.count - index)
            if colspan == cell.colspan && rowspan == cell.rowspan { return cell }
            return InstantPageTableCell(text: cell.text, header: cell.header, alignment: cell.alignment, verticalAlignment: cell.verticalAlignment, colspan: colspan, rowspan: rowspan)
        })
    }
}
