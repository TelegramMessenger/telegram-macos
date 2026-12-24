import LoomCore; import Foundation; import PlatformServices
import Postbox
import TelegramCore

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
