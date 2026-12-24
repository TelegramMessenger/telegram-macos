import Foundation
import TelegramCore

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

@usableFromInline struct InstantPageTableRowSpans<Cell> {
    @usableFromInline struct Span {
        @usableFromInline let row: Int
        @usableFromInline let column: Int
        @usableFromInline let colspan: Int
        @usableFromInline let rowspan: Int
        @usableFromInline let minimumHeight: CGFloat
        @usableFromInline let cell: Cell

        @inlinable init(row: Int, column: Int, colspan: Int, rowspan: Int, minimumHeight: CGFloat, cell: Cell) {
            self.row = row
            self.column = column
            self.colspan = colspan
            self.rowspan = rowspan
            self.minimumHeight = minimumHeight
            self.cell = cell
        }
    }

    @usableFromInline var spans: [Int: [Span]] = [:]
    @usableFromInline var heights: [Int: CGFloat] = [:]

    @inlinable init() {}

    @inlinable func hasSpans(in row: Int) -> Bool {
        return spans[row] != nil
    }

    @inlinable mutating func add(row: Int, column: Int, colspan: Int, rowspan: Int, height: CGFloat, cell: Cell) {
        let span = Span(row: row, column: column, colspan: colspan, rowspan: rowspan, minimumHeight: height, cell: cell)
        for coveredRow in row ..< row + rowspan {
            spans[coveredRow, default: []].append(span)
        }
    }

    @inlinable func skipCoveredColumns(in row: Int, column: inout Int, x: inout CGFloat, columnWidths: [CGFloat]) {
        guard let rowSpans = spans[row] else { return }
        for span in rowSpans.sorted(by: { $0.column < $1.column }) where span.column == column {
            x = tableSpanWidth(columnWidths, column: column, span: span.colspan, initial: x)
            column += span.colspan
        }
    }

    @inlinable mutating func finish(row: Int, height: CGFloat, finalize: (Cell, CGFloat) -> Void) -> CGFloat {
        heights[row] = height
        guard let rowSpans = spans[row] else { return height }
        var rowHeight = height
        var completedColumns: [Int: Set<Int>] = [:]
        for span in rowSpans {
            let end = span.row + span.rowspan
            guard heights[end - 1] != nil else { continue }
            var cellHeight: CGFloat = 0.0
            for coveredRow in span.row ..< end {
                cellHeight += heights[coveredRow] ?? 0.0
                completedColumns[coveredRow, default: []].insert(span.column)
            }
            if span.minimumHeight > cellHeight {
                rowHeight += span.minimumHeight - cellHeight
                cellHeight = span.minimumHeight
                heights[row] = rowHeight
            }
            finalize(span.cell, cellHeight)
        }
        for (coveredRow, columns) in completedColumns {
            spans[coveredRow]?.removeAll { columns.contains($0.column) }
            if spans[coveredRow]?.isEmpty == true {
                spans.removeValue(forKey: coveredRow)
            }
        }
        return rowHeight
    }
}

@usableFromInline package enum InstantPageTableRowMode {
    case reader, richMessage
}

@inlinable package func layoutInstantPageTableRows<Cell>(
    _ rows: [InstantPageTableRow],
    columnWidths: [CGFloat],
    borderWidth: CGFloat,
    mode: InstantPageTableRowMode,
    makeCell: (InstantPageTableCell, Int, Int, CGRect) -> (cell: Cell, height: CGFloat?),
    finalize: (Cell, CGFloat) -> Void
) -> CGFloat {
    var spans = InstantPageTableRowSpans<Cell>()
    var y = borderWidth / 2.0
    var totalHeight: CGFloat = 0.0
    for (rowIndex, row) in rows.enumerated() {
        var height: CGFloat = 0.0
        var hasContent = false
        var x = borderWidth / 2.0
        var column = 0
        var cells: [Cell] = []
        cells.reserveCapacity(row.cells.count)
        for cell in row.cells {
            if mode == .reader && spans.hasSpans(in: rowIndex) {
                hasContent = true
            }
            spans.skipCoveredColumns(in: rowIndex, column: &column, x: &x, columnWidths: columnWidths)
            let colspan = max(1, Int(clamping: cell.colspan))
            let rowspan = max(1, Int(clamping: cell.rowspan))
            let width = tableSpanWidth(columnWidths, column: column, span: colspan)
            let frame = CGRect(x: x, y: y, width: width, height: 20.0)
            let pending = makeCell(cell, rowIndex, column, frame)
            if pending.height != nil {
                hasContent = true
            }
            if rowspan == 1 {
                cells.append(pending.cell)
                if let measured = pending.height {
                    height = max(height, measured)
                }
            } else {
                spans.add(row: rowIndex, column: column, colspan: colspan, rowspan: rowspan,
                          height: pending.height ?? frame.height, cell: pending.cell)
            }
            column += colspan
            x += width
        }
        let heightBeforeSpans = hasContent ? height : 0.0
        if mode == .richMessage && spans.hasSpans(in: rowIndex) {
            hasContent = true
        }
        height = spans.finish(row: rowIndex, height: heightBeforeSpans, finalize: finalize)
        for cell in cells {
            finalize(cell, height)
        }
        if hasContent {
            totalHeight += height
            y += height
        }
    }
    return totalHeight + borderWidth
}

@inlinable func tableSpanWidth(_ columnWidths: [CGFloat], column: Int, span: Int, initial: CGFloat = 0.0) -> CGFloat {
    var width = initial
    let end = min(column + span, columnWidths.count)
    guard column < end else { return width }
    for index in column ..< end {
        width += columnWidths[index]
    }
    return width
}

func maxTableColumnCount(_ rows: [InstantPageTableRow]) -> Int {
    return rows.reduce(0) { Swift.max($0, $1.cells.count) }
}

func clampedTableSpan(_ value: Int32, max upperBound: Int) -> Int32 {
    if value <= 1 {
        return 1
    }
    return Int32(Swift.min(Int(value), Swift.max(upperBound, 1)))
}

package func tableRowsWithClampedSpans(_ rows: [InstantPageTableRow]) -> [InstantPageTableRow] {
    let columnBound = maxTableColumnCount(rows)
    return rows.enumerated().map { index, row in
        InstantPageTableRow(cells: row.cells.map { cell in
            let colspan = clampedTableSpan(cell.colspan, max: columnBound)
            let rowspan = clampedTableSpan(cell.rowspan, max: rows.count - index)
            if colspan == cell.colspan && rowspan == cell.rowspan {
                return cell
            }
            return InstantPageTableCell(text: cell.text, header: cell.header, alignment: cell.alignment, verticalAlignment: cell.verticalAlignment, colspan: colspan, rowspan: rowspan)
        })
    }
}
