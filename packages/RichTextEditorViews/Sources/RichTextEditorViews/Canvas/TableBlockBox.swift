import Foundation
import RichTextEditorCore

@available(macOS 12, *)
struct DocumentTableFrame: DocumentFacts {
    static let document = RichEditorLoom.requiredDocument("rich.editor.table-frame")

    struct Cell: Encodable, Equatable {
        let row: Int
        let column: Int
        let color: String
    }

    var over = false
    let border: CGFloat
    let columns: [CGFloat]
    let rows: [CGFloat]
    let cells: [Cell]
}

@available(macOS 12, *)
final class TableBlockBox: CanvasBlock {
    let id: BlockID
    let compact: Bool
    let bordered: Bool
    let columns: [ColumnSpec]
    var rowIDs: [BlockID]
    var rowIsHeader: [Bool]
    var rowMinHeights: [CGFloat] { didSet { cachedMeasureWidth = -1 } }
    var cellIDs: [[BlockID]]
    var cellBackgrounds: [[RGBAColor?]]
    let frameUnder = DocumentInk<DocumentTableFrame>()
    let frameOver = DocumentInk<DocumentTableFrame>()
    let cellHAlign: [[TextAlignment]]
    var cellVAlign: [[VerticalAlignment]] { didSet { cachedLayoutScrollX = .nan } }
    let cells: [[BlockStack]]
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

    private var cachedMeasureWidth: CGFloat = -1
    private struct Measurement {
        let height: CGFloat
        let keys: Range<Int>
    }

    private var cachedCellKeys: [BlockBox.LayoutKey] = []
    private var measurements: [[Measurement]] = []
    private var cachedTotalHeight: CGFloat = 0
    private var cachedLayoutOrigin: CGPoint = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    private var cachedLayoutScrollX: CGFloat = .nan
    private var cachedLayoutNodeStart: Int = Int.min

    var nodeSize: Int {
        cells.reduce(2) { total, row in
            total + row.reduce(2) { $0 + $1.nodeSize + 2 }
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
        guard cachedMeasureWidth == layoutWidth else { return false }
        for (r, row) in cells.enumerated() {
            for (c, stack) in row.enumerated() {
                let keys = measurements[r][c].keys
                guard stack.boxes.count == keys.count else { return false }
                for (index, box) in stack.boxes.enumerated() {
                    guard let block = box as? BlockBox, block.layoutKey == cachedCellKeys[keys.lowerBound + index] else { return false }
                }
            }
        }
        return true
    }

    private func ensureMeasured() {
        if columnWidths.isEmpty { computeColumnWidths() }
        if cellsMatchCache() { return }
        applyRenderOverrides()
        cachedCellKeys.removeAll(keepingCapacity: true)
        cachedCellKeys.reserveCapacity(cells.count * max(columnCount, 1))
        measurements = cells.map { row in
            row.enumerated().map { column, stack in
                let start = cachedCellKeys.count, width = cellContentWidth(column)
                var height: CGFloat = 0
                for box in stack.boxes {
                    box.setWidth(width)
                    height += box.height
                    if let block = box as? BlockBox { cachedCellKeys.append(block.layoutKey) }
                }
                return Measurement(height: height, keys: start ..< cachedCellKeys.count)
            }
        }
        rowHeights = measurements.enumerated().map { index, row in
            let tallest = row.reduce(CGFloat.zero) { max($0, $1.height) }
            return max(tallest + cellPadding * 2, rowMinHeights[index])
        }
        cachedTotalHeight = rowHeights.reduce(borderWidth) { $0 + ($1 + borderWidth) } + Self.bottomSpacing
        cachedMeasureWidth = layoutWidth
        cachedLayoutScrollX = .nan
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
        if geometryMatches && cachedLayoutNodeStart == nodeStart {
            return
        }
        var offset = nodeStart + 2
        let _: Void? = firstCellFrame { row, column, stack, rect in
            offset += stack.recompute(baseOffset: offset + row * 2) + 2
            guard !geometryMatches else { return nil }
            let measure = measurements[row][column]
            let free = max(0, rect.height - cellPadding * 2 - measure.height)
            let factor: CGFloat = switch cellVAlign[row][column] {
            case .top:
                0
            case .middle:
                0.5
            case .bottom:
                1
            }
            let origin = CGPoint(x: rect.minX + cellPadding, y: rect.minY + cellPadding + free * factor)
            stack.layout(origin: origin, width: cellContentWidth(column))
            if measure.keys.count == stack.boxes.count {
                for (index, box) in stack.boxes.enumerated() {
                    if let block = box as? BlockBox { cachedCellKeys[measure.keys.lowerBound + index] = block.layoutKey }
                }
            }
            return nil
        }
        cachedLayoutOrigin = frame.origin
        cachedLayoutScrollX = scrollX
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
            box.textOffset(at: pos).map { (stack, box, $0, index) }
        }
    }

    func cellLocation(containing pos: Int) -> (row: Int, column: Int)? {
        findCell(at: pos) { row, column, _, _, box in
            box.textOffset(at: pos, includingSecondary: true) == nil ? nil : (row, column)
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

    func isHeaderRow(_ r: Int) -> Bool { rowIsHeader.indices.contains(r) && rowIsHeader[r] }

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

    let textLayout = BlockLayout(width: 1)
}
