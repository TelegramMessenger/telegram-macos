import CoreGraphics
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class TableBlockBox: CanvasBlock {
    let id: BlockID
    let compact: Bool
    let bordered: Bool
    let columns: [ColumnSpec]
    var rowIDs: [BlockID]
    var rowIsHeader: [Bool]
    var rowMinHeights: [CGFloat]
    var cellIDs: [[BlockID]]
    var cellBackgrounds: [[RGBAColor?]]
    private let frameInk = DocumentTableFrameInk()
    var cellHAlign: [[TextAlignment]]
    var cellVAlign: [[VerticalAlignment]]
    var cells: [[BlockStack]]
    let mapper: AttributedStringMapper

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    private(set) var layoutWidth: CGFloat
    var columnWidths: [CGFloat] = []
    var rowHeights: [CGFloat] = []
    var scrollX: CGFloat = 0

    static let cellPadding: CGFloat = 6
    private var cellPadding: CGFloat { compact ? TableBlockBox.cellPadding / 2.0 : TableBlockBox.cellPadding }
    static let border: CGFloat = 1
    var borderWidth: CGFloat { bordered ? TableBlockBox.border : 0 }
    static let minColumnWidth: CGFloat = 110
    static let outerCornerRadius: CGFloat = 8
    static let bottomSpacing: CGFloat = 20

    init(table: TableBlock, mapper: AttributedStringMapper, width: CGFloat) {
        id = table.id
        compact = table.compact
        bordered = table.bordered
        columns = table.columns
        rowIDs = table.rows.map { $0.id }
        rowIsHeader = table.rows.map { $0.isHeader }
        rowMinHeights = table.rows.map { CGFloat($0.height ?? 0) }
        cellIDs = table.rows.map { $0.cells.map { $0.id } }
        cellBackgrounds = table.rows.map { $0.cells.map { $0.background } }
        cellHAlign = table.rows.map { $0.cells.map { $0.horizontalAlignment } }
        cellVAlign = table.rows.map { $0.cells.map { $0.verticalAlignment } }
        self.mapper = mapper
        layoutWidth = max(width, 1)
        cells = table.rows.map { row in
            row.cells.map { c in
                BlockStack(boxes: c.blocks.compactMap { block in
                    guard case .paragraph(let paragraph) = block else { return nil }
                    return BlockBox(paragraph: paragraph, mapper: mapper, width: 100)
                })
            }
        }
        applyRenderOverrides()
    }

    var rowCount: Int { cells.count }
    var columnCount: Int { columns.count }

    private struct CellBoxKey: Equatable {
        let objectID: ObjectIdentifier
        let contentVersion: UInt64
        let style: ParagraphStyleName
        let list: ListMembership?
        let paragraph: ParagraphAttributes
        let topInset: CGFloat
        let bottomInset: CGFloat

        init(_ block: BlockBox) {
            objectID = ObjectIdentifier(block)
            contentVersion = block.layout.contentVersion
            style = block.style
            list = block.listMembership
            paragraph = block.paragraphAttributes
            topInset = block.topInset
            bottomInset = block.bottomInset
        }
    }

    private var cachedMeasureWidth: CGFloat = -1
    private var cachedRowMinHeights: [CGFloat] = []
    private var cachedCellHAlign: [[TextAlignment]] = []
    private var cachedCellCounts: [Int] = []
    private var cachedCellKeys: [CellBoxKey] = []
    private var cachedCellHeights: [[CGFloat]] = []
    private var cachedTotalHeight: CGFloat = 0
    private var cachedNodeSize: Int = 0
    private var cachedLayoutOrigin: CGPoint = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    private var cachedLayoutScrollX: CGFloat = .nan
    private var cachedLayoutVAlign: [[VerticalAlignment]] = []
    private var cachedLayoutNodeStart: Int = Int.min

    var nodeSize: Int {
        if cellsMatchCache() {
            return cachedNodeSize
        }
        return cells.reduce(2) { total, row in
            total + row.reduce(2) { $0 + $1.boxes.reduce(2) { $0 + $1.nodeSize } }
        }
    }

    func setWidth(_ width: CGFloat) {
        let clamped = max(width, 1)
        guard clamped != layoutWidth || columnWidths.isEmpty else { return }
        layoutWidth = clamped
        computeColumnWidths()
    }

    private func computeColumnWidths() {
        let borders = borderWidth * CGFloat(columnCount + 1)
        let avail = max(layoutWidth - borders, CGFloat(columnCount))
        let sum = columns.reduce(0) { $0 + CGFloat($1.width) }
        if sum <= 0 {
            columnWidths = Array(repeating: max(avail / CGFloat(max(columnCount, 1)), TableBlockBox.minColumnWidth), count: columnCount)
        } else {
            let scale = avail / sum
            columnWidths = columns.map { max(CGFloat($0.width) * scale, TableBlockBox.minColumnWidth) }
        }
        scrollX = min(scrollX, maxScrollX)
    }

    var totalGridWidth: CGFloat {
        if columnWidths.isEmpty { computeColumnWidths() }
        return columnWidths.reduce(0) { $0 + $1 + borderWidth } + borderWidth
    }
    var maxScrollX: CGFloat { max(0, totalGridWidth - layoutWidth) }
    var contentMinX: CGFloat { frame.minX - scrollX }

    @discardableResult
    func scrollToReveal(column: Int) -> Bool {
        let limit = maxScrollX
        guard limit > 0, columnWidths.indices.contains(column) else { return false }
        var left = borderWidth
        for c in 0..<column { left += columnWidths[c] + borderWidth }
        let right = left + columnWidths[column] + borderWidth
        let margin: CGFloat = 16
        var target = scrollX
        if left - margin < scrollX {
            target = left - margin
        } else if right + margin > scrollX + layoutWidth {
            target = right + margin - layoutWidth
        }
        target = max(0, min(limit, target))
        guard target != scrollX else { return false }
        scrollX = target
        return true
    }

    private func cellContentWidth(_ col: Int) -> CGFloat { max(columnWidths[col] - borderWidth - cellPadding * 2, 1) }

    var height: CGFloat {
        ensureMeasured()
        return cachedTotalHeight
    }

    private func cellsMatchCache() -> Bool {
        guard cachedMeasureWidth == layoutWidth,
              cachedRowMinHeights == rowMinHeights,
              cachedCellHAlign == cellHAlign else {
            return false
        }
        var cellIndex = 0
        var keyIndex = 0
        for row in cells {
            for stack in row {
                guard cellIndex < cachedCellCounts.count, cachedCellCounts[cellIndex] == stack.boxes.count else {
                    return false
                }
                cellIndex += 1
                for box in stack.boxes {
                    guard keyIndex < cachedCellKeys.count, let block = box as? BlockBox else {
                        return false
                    }
                    guard cachedCellKeys[keyIndex] == CellBoxKey(block) else { return false }
                    keyIndex += 1
                }
            }
        }
        return cellIndex == cachedCellCounts.count && keyIndex == cachedCellKeys.count
    }

    private func ensureMeasured() {
        if columnWidths.isEmpty { computeColumnWidths() }
        if cellsMatchCache() { return }
        applyRenderOverrides()
        var nextRowHeights: [CGFloat] = []
        nextRowHeights.reserveCapacity(cells.count)
        var nextCellHeights: [[CGFloat]] = []
        nextCellHeights.reserveCapacity(cells.count)
        var nextCounts: [Int] = []
        nextCounts.reserveCapacity(cells.count * max(columnCount, 1))
        var nextKeys: [CellBoxKey] = []
        nextKeys.reserveCapacity(cells.count * max(columnCount, 1))
        var allBlockBoxes = true
        var totalGridHeight = borderWidth
        var totalTokens = 0

        for (r, row) in cells.enumerated() {
            var maxH: CGFloat = 0
            var rowCellHeights: [CGFloat] = []
            rowCellHeights.reserveCapacity(row.count)
            var rowTokens = 0
            for (c, stack) in row.enumerated() {
                let cw = cellContentWidth(c)
                var probe: CGFloat = 0
                var stackTokenSum = 0
                nextCounts.append(stack.boxes.count)
                for box in stack.boxes {
                    box.setWidth(cw)
                    probe += box.height
                    stackTokenSum += box.nodeSize
                    if let block = box as? BlockBox {
                        nextKeys.append(CellBoxKey(block))
                    } else {
                        allBlockBoxes = false
                    }
                }
                rowCellHeights.append(probe)
                maxH = max(maxH, probe)
                rowTokens += stackTokenSum + 2
            }
            let rowH = max(maxH + cellPadding * 2, rowMinHeights[r])
            nextRowHeights.append(rowH)
            nextCellHeights.append(rowCellHeights)
            totalGridHeight += rowH + borderWidth
            totalTokens += rowTokens + 2
        }

        rowHeights = nextRowHeights
        cachedCellHeights = nextCellHeights
        cachedTotalHeight = totalGridHeight + TableBlockBox.bottomSpacing
        cachedNodeSize = totalTokens + 2
        if allBlockBoxes {
            cachedMeasureWidth = layoutWidth
            cachedRowMinHeights = rowMinHeights
            cachedCellHAlign = cellHAlign
            cachedCellCounts = nextCounts
            cachedCellKeys = nextKeys
        } else {
            cachedMeasureWidth = -1
            cachedCellCounts = []
            cachedCellKeys = []
        }
        cachedLayoutOrigin = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    }

    func currentBlock() -> Block {
        let rows = cells.enumerated().map { rowIndex, row in
            let modelCells = row.enumerated().map { columnIndex, stack in
                let blocks = stack.boxes.map { box in
                    let block = box.currentBlock()
                    return rowIndex == 0 ? Self.strippingBold(block) : block
                }
                return Cell(id: cellIDs[rowIndex][columnIndex], blocks: blocks, background: cellBackgrounds[rowIndex][columnIndex],
                            horizontalAlignment: cellHAlign[rowIndex][columnIndex], verticalAlignment: cellVAlign[rowIndex][columnIndex])
            }
            let height = rowMinHeights[rowIndex]
            return Row(id: rowIDs[rowIndex], height: height > 0 ? Double(height) : nil,
                       isHeader: rowIsHeader[rowIndex], cells: modelCells)
        }
        return .table(TableBlock(id: id, columns: columns, rows: rows, compact: compact, bordered: bordered))
    }

    private func applyRenderOverrides() {
        for (r, row) in cells.enumerated() {
            for (c, stack) in row.enumerated() {
                let alignment = (cellHAlign.indices.contains(r) && cellHAlign[r].indices.contains(c)) ? cellHAlign[r][c] : .natural
                for box in stack.boxes {
                    (box as? BlockBox)?.applyDisplayOverride(alignment: alignment, forceBold: r == 0, mapper: mapper)
                }
            }
        }
    }

    private static func strippingBold(_ block: Block) -> Block {
        guard case .paragraph(var p) = block else { return block }
        p.runs = p.runs.map { run in var r = run; r.attributes.bold = false; return r }
        return .paragraph(p)
    }

    func recompute() {
        ensureMeasured()
        let geometryMatches = cachedLayoutOrigin == frame.origin
            && cachedLayoutScrollX == scrollX
            && cachedLayoutVAlign == cellVAlign
        if geometryMatches && cachedLayoutNodeStart == nodeStart {
            return
        }
        if geometryMatches {
            var pos = nodeStart + 1
            for row in cells {
                pos += 1
                for stack in row {
                    pos += 1
                    pos += stack.recompute(baseOffset: pos - 1)
                    pos += 1
                }
                pos += 1
            }
            cachedLayoutNodeStart = nodeStart
            return
        }
        var pos = nodeStart + 1
        var y = frame.minY + borderWidth
        var updatedKeys: [CellBoxKey] = []
        let trackKeys = cachedMeasureWidth == layoutWidth
        if trackKeys {
            updatedKeys.reserveCapacity(cachedCellKeys.count)
        }
        for (r, row) in cells.enumerated() {
            pos += 1
            var x = contentMinX + borderWidth
            for (c, stack) in row.enumerated() {
                pos += 1
                let cw = columnWidths[c]
                let contentWidth = cellContentWidth(c)
                let contentH = cachedCellHeights[r][c]
                let free = max(0, (rowHeights[r] - cellPadding * 2) - contentH)
                let vAlign = (cellVAlign.indices.contains(r) && cellVAlign[r].indices.contains(c)) ? cellVAlign[r][c] : .top
                let vFactor: CGFloat = { switch vAlign { case .top: return 0; case .middle: return 0.5; case .bottom: return 1 } }()
                let contentOrigin = CGPoint(x: x + cellPadding, y: y + cellPadding + free * vFactor)
                pos += stack.recompute(baseOffset: pos - 1)
                _ = stack.layout(origin: contentOrigin, width: contentWidth)
                if trackKeys {
                    for box in stack.boxes {
                        if let block = box as? BlockBox {
                            updatedKeys.append(CellBoxKey(block))
                        }
                    }
                }
                pos += 1
                x += cw + borderWidth
            }
            pos += 1
            y += rowHeights[r] + borderWidth
        }
        if trackKeys && updatedKeys.count == cachedCellKeys.count {
            cachedCellKeys = updatedKeys
        }
        cachedLayoutOrigin = frame.origin
        cachedLayoutScrollX = scrollX
        cachedLayoutVAlign = cellVAlign
        cachedLayoutNodeStart = nodeStart
    }

    var isTextuallyEmpty: Bool {
        cells.allSatisfy { row in
            row.allSatisfy { stack in stack.boxes.allSatisfy { $0.textLength == 0 } }
        }
    }

    func leafRegions() -> [LeafTextRegion] { cells.flatMap { $0.flatMap { $0.leafRegions() } } }

    func cellStack(containing pos: Int) -> (stack: BlockStack, box: CanvasBlock, local: Int, index: Int)? {
        findCell(at: pos) { _, _, stack, index, box in
            let local: Int?
            if let paragraph = box as? BlockBox {
                let start = paragraph.globalStart
                local = pos >= start && pos <= start + paragraph.length ? pos - start : nil
            } else {
                local = box.primaryTextOffset(at: pos)
            }
            return local.map { (stack, box, $0, index) }
        }
    }

    func cellLocation(containing pos: Int) -> (row: Int, column: Int)? {
        findCell(at: pos) { row, column, _, _, box in
            let containsPosition: Bool
            if let paragraph = box as? BlockBox {
                containsPosition = pos >= paragraph.globalStart && pos <= paragraph.globalStart + paragraph.length
            } else {
                containsPosition = box.leafRegions().contains { pos >= $0.globalStart && pos <= $0.globalStart + $0.length }
            }
            return containsPosition ? (row, column) : nil
        }
    }

    private func findCell<Result>(at position: Int, _ match: (Int, Int, BlockStack, Int, CanvasBlock) -> Result?) -> Result? {
        guard position >= nodeStart, position < nodeStart + nodeSize else { return nil }
        for (row, stacks) in cells.enumerated() {
            for (column, stack) in stacks.enumerated() {
                for (index, box) in stack.boxes.enumerated() {
                    if let result = match(row, column, stack, index, box) { return result }
                }
            }
        }
        return nil
    }

    func cellTextStart(row: Int, column: Int) -> Int? {
        guard cells.indices.contains(row), cells[row].indices.contains(column) else { return nil }
        return cells[row][column].leafRegions().first?.globalStart
    }

    func cellRect(row: Int, column: Int) -> CGRect? {
        guard cells.indices.contains(row), cells[row].indices.contains(column),
              rowHeights.indices.contains(row), columnWidths.indices.contains(column) else { return nil }
        var y = frame.minY + borderWidth
        for r in 0..<row { y += rowHeights[r] + borderWidth }
        var x = contentMinX + borderWidth
        for c in 0..<column { x += columnWidths[c] + borderWidth }
        return CGRect(x: x, y: y, width: columnWidths[column], height: rowHeights[row])
    }

    func rowIndex(atY y: CGFloat) -> Int { bandIndex(at: y, origin: frame.minY, sizes: rowHeights) }
    func columnIndex(atX x: CGFloat) -> Int { bandIndex(at: x, origin: contentMinX, sizes: columnWidths) }

    private func bandIndex(at coordinate: CGFloat, origin: CGFloat, sizes: [CGFloat]) -> Int {
        var start = origin + borderWidth
        for (index, size) in sizes.enumerated() {
            let end = start + size
            if coordinate < end + borderWidth / 2 { return index }
            start = end + borderWidth
        }
        return max(sizes.count - 1, 0)
    }

    func headerRowBackgroundRect() -> CGRect? {
        guard rowCount > 0, !rowHeights.isEmpty else { return nil }
        let totalW = totalGridWidth
        let height = borderWidth + rowHeights[0] + borderWidth
        return CGRect(x: contentMinX, y: frame.minY, width: totalW, height: height)
    }

    func isHeaderRow(_ r: Int) -> Bool { rowIsHeader.indices.contains(r) && rowIsHeader[r] }

    func contextualPaint() -> [LoomContextPaint] {
        let totalW = totalGridWidth
        let totalH = borderWidth + rowHeights.reduce(0) { $0 + $1 + borderWidth }
        let origin = CGPoint(x: contentMinX, y: frame.minY)
        var cells: [DocumentTableFrameInk.Cell] = []
        var text: [LoomContextPaint] = []
        _ = firstCellFrame { row, column, stack, rect -> Void? in
            if let background = cellBackgrounds[row][column] {
                cells.append(.init(rect: rect.offsetBy(dx: -origin.x, dy: -origin.y), color: background))
            }
            text.append(contentsOf: stack.contextualPaint())
            return nil
        }
        var verticals: [CGFloat] = []
        var x = borderWidth
        for width in columnWidths.dropLast() {
            x += width
            verticals.append(x)
            x += borderWidth
        }
        var horizontals: [CGFloat] = []
        var y = borderWidth
        for height in rowHeights.dropLast() {
            y += height
            horizontals.append(y)
            y += borderWidth
        }
        let headerHeight = headerRowBackgroundRect()?.height ?? 0
        let ink = frameInk.paint(.init(width: totalW, height: totalH, border: borderWidth, headerHeight: headerHeight, cells: cells,
                                       verticals: bordered ? verticals : [], horizontals: bordered ? horizontals : [],
                                       dark: mapper.appearance.isDark))
        let place = CGAffineTransform(translationX: origin.x, y: origin.y)
        var content: [LoomContextPaint] = [.transformed(place, [ink.under])]
        content.append(contentsOf: text)
        if bordered { content.append(.transformed(place, [ink.over])) }
        return visibleRect.map { [.clipped(.rect($0), content)] } ?? content
    }

    var visibleRect: CGRect? {
        totalGridWidth > layoutWidth ? CGRect(x: frame.minX, y: frame.minY, width: layoutWidth, height: frame.height) : nil
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        guard rowCount > 0, columnCount > 0 else { return nodeStart + 1 }
        let hit = firstCellFrame { row, column, stack, rect -> Int? in
            let lastInRow = column == cells[row].count - 1 && point.y >= rect.minY && point.y < rect.maxY
            return rect.contains(point) || lastInRow ? stack.closestPosition(toCanvasPoint: point) : nil
        }
        return hit ?? cells.last?.last?.closestPosition(toCanvasPoint: point) ?? nodeStart + 1
    }

    private func firstCellFrame<Result>(_ visit: (Int, Int, BlockStack, CGRect) -> Result?) -> Result? {
        var y = frame.minY + borderWidth
        for (row, stacks) in cells.enumerated() {
            let height = rowHeights[row]
            var x = contentMinX + borderWidth
            for (column, stack) in stacks.enumerated() {
                let width = columnWidths[column]
                let frame = CGRect(x: x, y: y, width: width, height: height)
                if let result = visit(row, column, stack, frame) { return result }
                x += width + borderWidth
            }
            y += height + borderWidth
        }
        return nil
    }

    private let emptyLayout = BlockLayout(width: 1)
    var textLayout: BlockLayout { emptyLayout }
    var textStart: Int { nodeStart }
    var textLength: Int { 0 }
    var textOrigin: CGPoint { frame.origin }
}
