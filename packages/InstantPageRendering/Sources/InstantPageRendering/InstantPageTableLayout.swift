import Cocoa
import Foundation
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

private extension TableHorizontalAlignment {
    var textAlignment: NSTextAlignment {
        switch self {
        case .left:
            return .left
        case .center:
            return .center
        case .right:
            return .right
        }
    }
}

private struct TableCellPosition {
    let row: Int
    let column: Int
}

private struct PendingTableCell {
    let position: TableCellPosition
    let cell: InstantPageTableCell
    let frame: CGRect
    let filled: Bool
    let textItem: InstantPageTextItem?
    let hasAdditionalItems: Bool
    let adjacentSides: InstantPageTableSides

    var colspan: Int {
        return cell.colspan > 1 ? Int(clamping: cell.colspan) : 1
    }

    var rowspan: Int {
        return cell.rowspan > 1 ? Int(clamping: cell.rowspan) : 1
    }
}

private struct TableRowWidths {
    var minColumnWidths: [Int: CGFloat]
    var maxColumnWidths: [Int: CGFloat]
}

public let instantPageTableCellInsets = NSEdgeInsetsMake(14.0, 12.0, 14.0, 12.0)
let instantPageTableBorderWidth: CGFloat = 1.0
public let instantPageTableCornerRadius: CGFloat = 5.0

private struct TableTextMetrics {
    let lineHeight: CGFloat
    let baselineShift: CGFloat
}

private func tableTextMetrics(_ item: InstantPageTextItem) -> TableTextMetrics? {
    let string = item.attributedString
    guard string.length > 0 else {
        return nil
    }
    var foundFont = string.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
    if foundFont == nil {
        string.enumerateAttributes(in: NSMakeRange(0, string.length), options: []) { attributes, _, stop in
            if let candidate = attributes[.font] as? NSFont {
                foundFont = candidate
                stop.pointee = true
            }
        }
    }
    guard let font = foundFont else {
        return nil
    }
    var lineSpacingFactor: CGFloat = 1.12
    if let attribute = string.attribute(.instantPageLineSpacingFactorAttribute, at: 0, effectiveRange: nil) as? NSNumber {
        lineSpacingFactor = CGFloat(attribute.floatValue)
    }
    let fontLineHeight = floor(font.ascender + font.descender)
    let lineAdvance = fontLineHeight + floor(fontLineHeight * lineSpacingFactor)
    guard lineAdvance > 0.0 else {
        return nil
    }
    let loomBaseline = (lineAdvance - (font.ascender - font.descender)) / 2.0 + font.ascender
    return TableTextMetrics(lineHeight: lineAdvance, baselineShift: fontLineHeight - loomBaseline)
}

private func verticalTextOffset(_ verticalAlignment: TableVerticalAlignment, height: CGFloat, boundingHeight: CGFloat, insets: NSEdgeInsets) -> CGFloat {
    switch verticalAlignment {
    case .top:
        return insets.top
    case .middle:
        return (boundingHeight - height) / 2.0
    case .bottom:
        return boundingHeight - height - insets.bottom
    }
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
    let rowBound = rows.count
    return rows.map { row in
        InstantPageTableRow(cells: row.cells.map { cell in
            let colspan = clampedTableSpan(cell.colspan, max: columnBound)
            let rowspan = clampedTableSpan(cell.rowspan, max: rowBound)
            if colspan == cell.colspan && rowspan == cell.rowspan {
                return cell
            }
            return InstantPageTableCell(text: cell.text, header: cell.header, alignment: cell.alignment, verticalAlignment: cell.verticalAlignment, colspan: colspan, rowspan: rowspan)
        })
    }
}

public func layoutInstantPageTable(rtl: Bool, rows unclampedRows: [InstantPageTableRow], styleStack: InstantPageTextStyleStack, bordered: Bool, striped: Bool, boundingWidth: CGFloat, media: [MediaId: Media], webpage: TelegramMediaWebpage) -> InstantPageTableLayout {
    if unclampedRows.count == 0 {
        return .empty
    }

    let insets = instantPageTableCellInsets
    let rows = tableRowsWithClampedSpans(unclampedRows)

    let borderWidth = bordered ? instantPageTableBorderWidth : 0.0
    let totalCellPadding = insets.left + insets.right
    let cellWidthLimit = boundingWidth - totalCellPadding
    var tableRows: [TableRowWidths] = []
    var columnCount: Int = 0

    var columnSpans: [Range<Int>: (CGFloat, CGFloat)] = [:]
    var rowSpans: [Int: [(Int, Int)]] = [:]

    var r: Int = 0
    for row in rows {
        var minColumnWidths: [Int: CGFloat] = [:]
        var maxColumnWidths: [Int: CGFloat] = [:]
        var i: Int = 0
        for cell in row.cells {
            if let rowSpan = rowSpans[r] {
                for columnAndSpan in rowSpan {
                    if columnAndSpan.0 == i {
                        i += columnAndSpan.1
                    } else {
                        break
                    }
                }
            }

            var minCellWidth: CGFloat = 1.0
            var maxCellWidth: CGFloat = 1.0
            if let text = cell.text {
                if let shortestTextItem = layoutTextItemWithString(attributedStringForRichText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding), boundingWidth: cellWidthLimit, offset: CGPoint(), media: media, webpage: webpage, minimizeWidth: true).0 {
                    minCellWidth = shortestTextItem.effectiveWidth() + totalCellPadding
                }

                if let longestTextItem = layoutTextItemWithString(attributedStringForRichText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding), boundingWidth: cellWidthLimit, offset: CGPoint(), media: media, webpage: webpage).0 {
                    maxCellWidth = max(minCellWidth, longestTextItem.effectiveWidth() + totalCellPadding)
                }
            }
            if cell.colspan > 1 {
                minColumnWidths[i] = 1.0
                maxColumnWidths[i] = 1.0

                let spanRange = i ..< i + Int(cell.colspan)
                if let (minSpanWidth, maxSpanWidth) = columnSpans[spanRange] {
                    columnSpans[spanRange] = (max(minSpanWidth, minCellWidth), max(maxSpanWidth, maxCellWidth))
                } else {
                    columnSpans[spanRange] = (minCellWidth, maxCellWidth)
                }
            } else {
                minColumnWidths[i] = minCellWidth
                maxColumnWidths[i] = maxCellWidth
            }

            let colspan = cell.colspan > 1 ? Int(clamping: cell.colspan) : 1
            if cell.rowspan > 1 {
                for j in r ..< r + Int(cell.rowspan) {
                    if rowSpans[j] == nil {
                        rowSpans[j] = [(i, colspan)]
                    } else {
                        rowSpans[j]!.append((i, colspan))
                    }
                }
            }

            i += colspan
        }
        tableRows.append(TableRowWidths(minColumnWidths: minColumnWidths, maxColumnWidths: maxColumnWidths))
        columnCount = max(columnCount, row.cells.count)
        r += 1
    }

    let maxContentWidth = boundingWidth - borderWidth
    var availableWidth = maxContentWidth
    var minColumnWidths: [Int: CGFloat] = [:]
    var maxColumnWidths: [Int: CGFloat] = [:]
    var maxTotalWidth: CGFloat = 0.0
    for i in 0 ..< columnCount {
        var minWidth: CGFloat = 1.0
        var maxWidth: CGFloat = 1.0
        for row in tableRows {
            if let columnWidth = row.minColumnWidths[i] {
                minWidth = max(minWidth, columnWidth)
            }
            if let columnWidth = row.maxColumnWidths[i] {
                maxWidth = max(maxWidth, columnWidth)
            }
        }
        minColumnWidths[i] = minWidth
        maxColumnWidths[i] = maxWidth
        availableWidth -= minWidth
        maxTotalWidth += maxWidth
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
    var origin: CGPoint = CGPoint(x: borderWidth / 2.0, y: borderWidth / 2.0)
    var totalHeight: CGFloat = 0.0
    var rowHeights: [Int: CGFloat] = [:]

    var awaitingSpanCells: [Int: [(Int, PendingTableCell)]] = [:]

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

    for i in 0 ..< rows.count {
        let row = rows[i]
        var maxRowHeight: CGFloat = 0.0
        var isEmptyRow = true
        origin.x = borderWidth / 2.0

        var k: Int = 0
        var rowCells: [PendingTableCell] = []

        for cell in row.cells {
            if let cells = awaitingSpanCells[i] {
                isEmptyRow = false
                for colAndCell in cells {
                    let spanning = colAndCell.1
                    if spanning.position.column == k {
                        for j in 0 ..< spanning.colspan {
                            if let width = finalColumnWidths[k + j] {
                                origin.x += width
                            }
                        }
                        k += spanning.colspan
                    } else {
                        break
                    }
                }
            }

            var cellWidth: CGFloat = 0.0
            let colspan: Int = cell.colspan > 1 ? Int(clamping: cell.colspan) : 1
            let rowspan: Int = cell.rowspan > 1 ? Int(clamping: cell.rowspan) : 1
            for j in 0 ..< colspan {
                if let width = finalColumnWidths[k + j] {
                    cellWidth += width
                }
            }

            var item: InstantPageTextItem?
            var hasAdditionalItems = false
            var cellHeight: CGFloat?
            if let text = cell.text {
                let textBoundingWidth = cellWidth - totalCellPadding
                let (textItem, laidOutItems, _) = layoutTextItemWithString(attributedStringForRichText(text, styleStack: styleStack, boundingWidth: textBoundingWidth), boundingWidth: textBoundingWidth, alignment: cell.alignment.textAlignment, offset: CGPoint(), media: media, webpage: webpage)
                if let textItem = textItem {
                    isEmptyRow = false
                    cellHeight = ceil(textItem.frame.height) + insets.top + insets.bottom
                    item = textItem
                }
                for additional in laidOutItems where !(additional is InstantPageTextItem) {
                    isEmptyRow = false
                    hasAdditionalItems = true
                    let additionalHeight = ceil(additional.frame.height) + insets.top + insets.bottom - 10.0
                    if let currentCellHeight = cellHeight {
                        cellHeight = max(currentCellHeight, additionalHeight)
                    } else {
                        cellHeight = additionalHeight
                    }
                }
            }
            var filled = cell.header
            if !filled && striped {
                filled = i % 2 == 0
            }
            var adjacentSides: InstantPageTableSides = []
            if i == 0 {
                adjacentSides.insert(.top)
            }
            if i == rows.count - 1 {
                adjacentSides.insert(.bottom)
            }
            if k == 0 {
                adjacentSides.insert(.left)
            }
            if k + colspan == columnCount {
                adjacentSides.insert(.right)
            }
            let rowCell = PendingTableCell(position: TableCellPosition(row: i, column: k), cell: cell, frame: CGRect(x: origin.x, y: origin.y, width: cellWidth, height: cellHeight ?? 20.0), filled: filled, textItem: item, hasAdditionalItems: hasAdditionalItems, adjacentSides: adjacentSides)
            if rowspan == 1 {
                rowCells.append(rowCell)
                if let cellHeight = cellHeight {
                    maxRowHeight = max(maxRowHeight, cellHeight)
                }
            } else {
                for j in i ..< i + rowspan {
                    if awaitingSpanCells[j] == nil {
                        awaitingSpanCells[j] = [(k, rowCell)]
                    } else {
                        awaitingSpanCells[j]!.append((k, rowCell))
                    }
                }
            }

            k += colspan
            origin.x += cellWidth
        }

        if !isEmptyRow {
            rowHeights[i] = maxRowHeight
        } else {
            rowHeights[i] = 0.0
            maxRowHeight = 0.0
        }

        var completedSpans = [Int: Set<Int>]()
        if let cells = awaitingSpanCells[i] {
            for colAndCell in cells {
                let spanning = colAndCell.1
                let utmostRow = spanning.position.row + spanning.rowspan - 1
                if rowHeights[utmostRow] == nil {
                    continue
                }

                var cellHeight: CGFloat = 0.0
                for k in spanning.position.row ..< utmostRow + 1 {
                    if let height = rowHeights[k] {
                        cellHeight += height
                    }

                    if completedSpans[k] == nil {
                        var set = Set<Int>()
                        set.insert(colAndCell.0)
                        completedSpans[k] = set
                    } else {
                        completedSpans[k]!.insert(colAndCell.0)
                    }
                }

                if spanning.frame.height > cellHeight {
                    let delta = spanning.frame.height - cellHeight
                    cellHeight = spanning.frame.height
                    maxRowHeight += delta
                    rowHeights[i] = maxRowHeight
                }

                finalize(spanning, height: cellHeight)
            }
        }

        for cell in rowCells {
            finalize(cell, height: maxRowHeight)
        }

        if !completedSpans.isEmpty {
            awaitingSpanCells = awaitingSpanCells.reduce([Int: [(Int, PendingTableCell)]]()) { (current, rowAndValue) in
                var result = current
                let cells = rowAndValue.value.filter({ column, _ in
                    if let completedSpansInRow = completedSpans[rowAndValue.key] {
                        return !completedSpansInRow.contains(column)
                    } else {
                        return true
                    }
                })
                if !cells.isEmpty {
                    result[rowAndValue.key] = cells
                }
                return result
            }
        }

        if !isEmptyRow {
            totalHeight += maxRowHeight
            origin.y += maxRowHeight
        }
    }
    totalHeight += borderWidth

    return InstantPageTableLayout(totalWidth: totalWidth, height: totalHeight, borderWidth: borderWidth, cells: finalizedCells, anchors: anchors)
}
