import LoomCore; import Foundation; import PlatformServices
import Postbox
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

public struct InstantPageTableCellLayout {
    public let frame: CGRect
    public let filled: Bool
    public let sides: InstantPageTableSides
    public let text: RichText?
    public let alignment: TableHorizontalAlignment
    public let textWidth: CGFloat
    public let textY: CGFloat
    public let lineHeight: CGFloat
    public let baselineShift: CGFloat
}

public struct InstantPageTableLayout {
    public let totalWidth: CGFloat
    public let height: CGFloat
    public let borderWidth: CGFloat
    public let cells: [InstantPageTableCellLayout]
    public let anchors: [String: (CGFloat, Bool)]

    static let empty = InstantPageTableLayout(totalWidth: 0.0, height: 0.0, borderWidth: 0.0, cells: [], anchors: [:])
}

extension TableHorizontalAlignment {
    var textAlignment: LoomTextAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }
}

struct InstantPageTableColumns {
    private var rowSpans: [Int: [Range<Int>]] = [:]

    mutating func place(_ cell: InstantPageTableCell, in row: Int, nextColumn: inout Int) -> Range<Int> {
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

struct InstantPageTableRowSpans<Cell> {
    private struct Span {
        let row: Int
        let column: Int
        let colspan: Int
        let rowspan: Int
        let minimumHeight: CGFloat
        let cell: Cell
    }

    private var spans: [Int: [Span]] = [:]
    private var heights: [Int: CGFloat] = [:]

    func hasSpans(in row: Int) -> Bool {
        return spans[row] != nil
    }

    mutating func add(row: Int, column: Int, colspan: Int, rowspan: Int, height: CGFloat, cell: Cell) {
        let span = Span(row: row, column: column, colspan: colspan, rowspan: rowspan, minimumHeight: height, cell: cell)
        for coveredRow in row ..< row + rowspan {
            spans[coveredRow, default: []].append(span)
        }
    }

    func skipCoveredColumns(in row: Int, column: inout Int, x: inout CGFloat, columnWidths: [CGFloat]) {
        guard let rowSpans = spans[row] else { return }
        for span in rowSpans.sorted(by: { $0.column < $1.column }) where span.column == column {
            x = tableSpanWidth(columnWidths, column: column, span: span.colspan, initial: x)
            column += span.colspan
        }
    }

    mutating func finish(row: Int, height: CGFloat, finalize: (Cell, CGFloat) -> Void) -> CGFloat {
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

enum InstantPageTableRowMode {
    case reader, richMessage
}

func layoutInstantPageTableRows<Cell>(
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

private struct PendingTableCell {
    let cell: InstantPageTableCell
    let frame: CGRect
    let filled: Bool
    let textItem: InstantPageTextItem?
    let hasAdditionalItems: Bool
    let adjacentSides: InstantPageTableSides

}

public let instantPageTableCellInsets = PlatformEdgeInsets(top: 14.0, left: 12.0, bottom: 14.0, right: 12.0)
let instantPageTableBorderWidth: CGFloat = 1.0

private struct TableTextMetrics {
    let lineHeight: CGFloat
    let baselineShift: CGFloat
}

private func tableTextMetrics(_ item: InstantPageTextItem) -> TableTextMetrics? {
    let string = item.text
    guard let font = instantPageFirstFont(string) else {
        return nil
    }
    var lineSpacingFactor: CGFloat = 1.12
    if let attribute = string.spans.first?.spacing {
        lineSpacingFactor = CGFloat(Float(attribute))
    }
    let fontLineHeight = floor(font.ascender + font.descender)
    let lineAdvance = fontLineHeight + floor(fontLineHeight * lineSpacingFactor)
    guard lineAdvance > 0.0 else {
        return nil
    }
    let loomBaseline = (lineAdvance - (font.ascender - font.descender)) / 2.0 + font.ascender
    return TableTextMetrics(lineHeight: lineAdvance, baselineShift: fontLineHeight - loomBaseline)
}

private func verticalTextOffset(_ verticalAlignment: TableVerticalAlignment, height: CGFloat, boundingHeight: CGFloat, insets: PlatformEdgeInsets) -> CGFloat {
    switch verticalAlignment {
    case .top:
        return insets.top
    case .middle:
        return (boundingHeight - height) / 2.0
    case .bottom:
        return boundingHeight - height - insets.bottom
    }
}

func tableSpanWidth(_ columnWidths: [CGFloat], column: Int, span: Int, initial: CGFloat = 0.0) -> CGFloat {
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

func tableRowsWithClampedSpans(_ rows: [InstantPageTableRow]) -> [InstantPageTableRow] {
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

public func layoutInstantPageTable(rtl: Bool, rows unclampedRows: [InstantPageTableRow], styleStack: InstantPageTextStyleStack, bordered: Bool, striped: Bool, boundingWidth: CGFloat, media: [MediaId: Media], webpage: TelegramMediaWebpage) -> InstantPageTableLayout {
    guard !unclampedRows.isEmpty else { return .empty }

    let insets = instantPageTableCellInsets
    let rows = tableRowsWithClampedSpans(unclampedRows)

    let borderWidth = bordered ? instantPageTableBorderWidth : 0.0
    let totalCellPadding = insets.left + insets.right
    let cellWidthLimit = boundingWidth - totalCellPadding
    var columnCount = 0
    var minColumnWidths: [Int: CGFloat] = [:]
    var maxColumnWidths: [Int: CGFloat] = [:]
    var columnSpans: [Range<Int>: (CGFloat, CGFloat)] = [:]
    var columnPlacement = InstantPageTableColumns()

    for (rowIndex, row) in rows.enumerated() {
        var nextColumn = 0
        for cell in row.cells {
            let columns = columnPlacement.place(cell, in: rowIndex, nextColumn: &nextColumn)
            var minimum: CGFloat = 1.0
            var preferred: CGFloat = 1.0
            if let text = cell.text {
                func measure(minimizeWidth: Bool) -> CGFloat? {
                    let spans = instantPageText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding)
                    let item = layoutTextItemWithString(spans, boundingWidth: cellWidthLimit, offset: .zero,
                                                        minimizeWidth: minimizeWidth).0
                    return item.map { $0.effectiveWidth() + totalCellPadding }
                }
                minimum = measure(minimizeWidth: true) ?? minimum
                if let longest = measure(minimizeWidth: false) {
                    preferred = max(minimum, longest)
                }
            }
            if cell.colspan > 1 {
                let span = columnSpans[columns]
                columnSpans[columns] = (max(span?.0 ?? minimum, minimum), max(span?.1 ?? preferred, preferred))
            } else {
                let index = columns.lowerBound
                minColumnWidths[index] = max(minColumnWidths[index] ?? 1.0, minimum)
                maxColumnWidths[index] = max(maxColumnWidths[index] ?? 1.0, preferred)
            }
        }
        columnCount = max(columnCount, nextColumn)
    }

    let maxContentWidth = boundingWidth - borderWidth
    var availableWidth = maxContentWidth
    var maxTotalWidth: CGFloat = 0.0
    for index in 0 ..< columnCount {
        let minimum = minColumnWidths[index] ?? 1.0
        let preferred = maxColumnWidths[index] ?? 1.0
        minColumnWidths[index] = minimum
        maxColumnWidths[index] = preferred
        availableWidth -= minimum
        maxTotalWidth += preferred
    }

    for (range, span) in columnSpans {
        let (minSpanWidth, maxSpanWidth) = span

        var minWidth: CGFloat = 0.0
        var maxWidth: CGFloat = 0.0
        for i in range {
            if let columnWidth = minColumnWidths[i] {
                minWidth += columnWidth
            }
            if let columnWidth = maxColumnWidths[i] {
                maxWidth += columnWidth
            }
        }

        if minWidth < minSpanWidth {
            let delta = minSpanWidth - minWidth
            for i in range {
                if let columnWidth = minColumnWidths[i] {
                    let growth = floor(delta / CGFloat(range.count))
                    minColumnWidths[i] = columnWidth + growth
                    availableWidth -= growth
                }
            }
        }

        if maxWidth < maxSpanWidth {
            let delta = maxSpanWidth - maxWidth
            for i in range {
                if let columnWidth = maxColumnWidths[i] {
                    let growth = round(delta / CGFloat(range.count))
                    maxColumnWidths[i] = columnWidth + growth
                    maxTotalWidth += growth
                }
            }
        }
    }

    var totalWidth = maxTotalWidth
    var finalColumnWidths: [Int: CGFloat] = [:]
    let widthToDistribute: CGFloat
    if availableWidth > 0 {
        widthToDistribute = availableWidth
        finalColumnWidths = minColumnWidths
    } else {
        widthToDistribute = maxContentWidth - maxTotalWidth
        finalColumnWidths = maxColumnWidths
    }

    if widthToDistribute > 0.0 {
        var distributedWidth = widthToDistribute
        for i in 0 ..< finalColumnWidths.count {
            var width = finalColumnWidths[i]!
            let maxWidth = maxColumnWidths[i]!
            let growth = min(round(widthToDistribute * maxWidth / maxTotalWidth), distributedWidth)
            width += growth
            distributedWidth -= growth
            finalColumnWidths[i] = width
        }
        totalWidth = boundingWidth
    } else {
        totalWidth += borderWidth
    }

    var finalizedCells: [InstantPageTableCellLayout] = []
    var anchors: [String: (CGFloat, Bool)] = [:]
    func finalize(_ pending: PendingTableCell, height: CGFloat) {
        guard pending.textItem != nil || pending.hasAdditionalItems else { return }
        var textY: CGFloat = 0.0
        var metrics: TableTextMetrics?
        if let textItem = pending.textItem {
            let offset = verticalTextOffset(pending.cell.verticalAlignment, height: textItem.frame.height, boundingHeight: height, insets: insets)
            textY = textItem.frame.minY + offset
            for (anchor, (lineIndex, empty)) in textItem.anchors where anchors[anchor] == nil {
                anchors[anchor] = (pending.frame.minY + textY + textItem.lines[lineIndex].frame.minY, empty)
            }
            metrics = tableTextMetrics(textItem)
        }
        var frame = CGRect(x: pending.frame.minX, y: pending.frame.minY, width: pending.frame.width, height: height)
        var sides = pending.adjacentSides
        if rtl {
            frame = CGRect(x: totalWidth - frame.minX - frame.width, y: frame.minY, width: frame.width, height: frame.height)
            if sides.contains(.left) && !sides.contains(.right) {
                sides.remove(.left)
                sides.insert(.right)
            } else if sides.contains(.right) && !sides.contains(.left) {
                sides.remove(.right)
                sides.insert(.left)
            }
        }
        finalizedCells.append(InstantPageTableCellLayout(
            frame: frame,
            filled: pending.filled,
            sides: sides,
            text: pending.textItem != nil ? pending.cell.text : nil,
            alignment: pending.cell.alignment,
            textWidth: max(0.0, pending.frame.width - totalCellPadding),
            textY: textY,
            lineHeight: metrics?.lineHeight ?? 0.0,
            baselineShift: metrics?.baselineShift ?? 0.0
        ))
    }

    let columnWidths = (0 ..< columnCount).map { finalColumnWidths[$0] ?? 0 }
    let totalHeight = layoutInstantPageTableRows(rows, columnWidths: columnWidths, borderWidth: borderWidth, mode: .reader, makeCell: { cell, row, column, frame in
        var item: InstantPageTextItem?
        var hasAdditionalItems = false
        var cellHeight: CGFloat?
        if let text = cell.text {
            let width = frame.width - totalCellPadding
            let spans = instantPageText(text, styleStack: styleStack, boundingWidth: width)
            let (measured, images, _) = layoutTextItemWithString(spans, boundingWidth: width, alignment: cell.alignment.textAlignment,
                                                                offset: .zero, media: media, webpage: webpage)
            item = measured
            cellHeight = measured.map { ceil($0.frame.height) + insets.top + insets.bottom }
            for height in images {
                hasAdditionalItems = true
                let additional = ceil(height) + insets.top + insets.bottom - 10.0
                cellHeight = cellHeight.map { max($0, additional) } ?? additional
            }
        }
        var sides: InstantPageTableSides = []
        if row == 0 { sides.insert(.top) }
        if row == rows.count - 1 { sides.insert(.bottom) }
        if column == 0 { sides.insert(.left) }
        if column + max(1, Int(clamping: cell.colspan)) == columnCount { sides.insert(.right) }
        let filled = cell.header || (striped && row.isMultiple(of: 2))
        return (PendingTableCell(cell: cell, frame: frame, filled: filled, textItem: item,
                                 hasAdditionalItems: hasAdditionalItems, adjacentSides: sides), cellHeight)
    }, finalize: finalize)

    return InstantPageTableLayout(totalWidth: totalWidth, height: totalHeight, borderWidth: borderWidth, cells: finalizedCells, anchors: anchors)
}
