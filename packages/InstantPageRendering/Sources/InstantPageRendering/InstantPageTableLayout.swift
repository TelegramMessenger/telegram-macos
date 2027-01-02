import LoomApp; import Foundation; import PlatformServices
import TelegramCore
import TelegramRust

public struct InstantPageTableCellLayout {
    public let index: Int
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

public let instantPageTableCellInsets = PlatformEdgeInsets(top: 14.0, left: 12.0, bottom: 14.0, right: 12.0)
let instantPageTableBorderWidth: CGFloat = 1.0

public func layoutInstantPageTable(rtl: Bool, rows unclampedRows: [InstantPageTableRow], styleStack: InstantPageTextStyleStack, bordered: Bool, striped: Bool, boundingWidth: CGFloat, media: [EngineMedia.Id: EngineMedia], webpage: TelegramMediaWebpage) -> InstantPageTableLayout {
    guard !unclampedRows.isEmpty, let placed = InstantPagePlacedTable(unclampedRows) else { return .empty }

    let insets = instantPageTableCellInsets
    let borderWidth = bordered ? instantPageTableBorderWidth : 0.0
    let totalCellPadding = insets.left + insets.right
    let cellWidthLimit = boundingWidth - totalCellPadding
    let flatCells = unclampedRows.flatMap(\.cells)

    var widthInput = [Double(placed.columnCount), Double(boundingWidth), Double(borderWidth), 0.0, 0.0]
    var spanIndices: [Range<Int>: Int] = [:]
    var spanWidths: [(columns: Range<Int>, minimum: CGFloat, preferred: CGFloat)] = []
    for (index, cell) in flatCells.enumerated() {
        let columns = placed.cells[index].columns
        var minimum: CGFloat = 1.0
        var preferred: CGFloat = 1.0
        if let text = cell.text {
            let spans = instantPageText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding)
            func measure(minimizeWidth: Bool) -> CGFloat? {
                let item = layoutTextItemWithString(spans, boundingWidth: cellWidthLimit, offset: .zero, minimizeWidth: minimizeWidth).0
                return item.map { $0.effectiveWidth() + totalCellPadding }
            }
            minimum = measure(minimizeWidth: true) ?? minimum
            if let longest = measure(minimizeWidth: false) { preferred = max(minimum, longest) }
        }
        if columns.count > 1 {
            if let index = spanIndices[columns] {
                spanWidths[index].minimum = max(spanWidths[index].minimum, minimum)
                spanWidths[index].preferred = max(spanWidths[index].preferred, preferred)
            } else {
                spanIndices[columns] = spanWidths.count
                spanWidths.append((columns, minimum, preferred))
            }
        } else {
            widthInput.append(Double(columns.lowerBound))
            widthInput.append(Double(minimum))
            widthInput.append(Double(preferred))
        }
    }

    widthInput[3] = Double((widthInput.count - 5) / 3)
    widthInput[4] = Double(spanWidths.count)
    for span in spanWidths {
        widthInput.append(Double(span.columns.lowerBound))
        widthInput.append(Double(span.columns.upperBound))
        widthInput.append(Double(span.minimum))
        widthInput.append(Double(span.preferred))
    }
    var widths = [Double](repeating: 0.0, count: 1 + placed.columnCount)
    guard telegram_page_table_column_widths(0, widthInput, widthInput.count * 8, &widths, widths.count * 8) == TELEGRAM_RUST_DONE else {
        return .empty
    }
    let totalWidth = CGFloat(widths[0])

    var measuredItems: [InstantPageTextItem?] = []
    measuredItems.reserveCapacity(flatCells.count)
    var hasAdditional: [Bool] = []
    hasAdditional.reserveCapacity(flatCells.count)
    let fieldsPerCell = 9
    var input = [2.0, Double(borderWidth), Double(placed.columnCount), widths[0], rtl ? 1.0 : 0.0]
    let widthsStart = input.count
    input.reserveCapacity(input.count + placed.columnCount + flatCells.count * fieldsPerCell)
    input.append(contentsOf: widths.dropFirst())
    var allImages: [Double] = []

    for (index, cell) in flatCells.enumerated() {
        var item: InstantPageTextItem?
        var images: [CGFloat] = []
        if let text = cell.text {
            let width = placed.spanWidth(input, widthsStart: widthsStart, columns: placed.cells[index].columns) - totalCellPadding
            let spans = instantPageText(text, styleStack: styleStack, boundingWidth: width)
            let result = layoutTextItemWithString(spans, boundingWidth: width, alignment: cell.alignment.textAlignment, offset: .zero, media: media, webpage: webpage)
            item = result.0
            images = result.1
        }
        measuredItems.append(item)
        hasAdditional.append(!images.isEmpty)
        let alignment: Double = switch cell.verticalAlignment {
        case .top: 0.0
        case .middle: 1.0
        case .bottom: 2.0
        }
        let imageStart = allImages.count
        for h in images { allImages.append(Double(h)) }
        if let item {
            let font = instantPageFirstFont(item.text)
            let spacing = item.text.spans.first?.spacing.map { Double(Float($0)) } ?? 1.12
            input.append(1.0)
            input.append(Double(item.frame.minY))
            input.append(Double(item.frame.height))
            input.append(alignment)
            input.append(Double(font?.ascender ?? 0.0))
            input.append(Double(font?.descender ?? 0.0))
            input.append(spacing)
        } else {
            input.append(contentsOf: [0.0, 0.0, 0.0, alignment, 0.0, 0.0, 1.12])
        }
        input.append(Double(imageStart))
        input.append(Double(images.count))
    }

    input.append(contentsOf: allImages)
    guard let layout = placed.layout(input, fieldsPerCell: fieldsPerCell) else {
        return .empty
    }

    var finalizedCells: [InstantPageTableCellLayout] = []
    finalizedCells.reserveCapacity(flatCells.count)
    var anchors: [String: (CGFloat, Bool)] = [:]
    let lastRow = unclampedRows.count - 1
    for base in stride(from: 1, to: layout.count, by: fieldsPerCell) {
        let i = Int(layout[base])
        guard measuredItems[i] != nil || hasAdditional[i] else { continue }
        let frame = CGRect(x: layout[base + 1], y: layout[base + 2], width: layout[base + 3], height: layout[base + 4])
        let textY = CGFloat(layout[base + 6])
        let cell = flatCells[i]
        let p = placed.cells[i]
        if let item = measuredItems[i] {
            for (anchor, (lineIndex, empty)) in item.anchors where anchors[anchor] == nil {
                anchors[anchor] = (frame.minY + textY + item.lines[lineIndex].frame.minY, empty)
            }
        }
        var sides: InstantPageTableSides = []
        if p.rows.lowerBound == 0 { sides.insert(.top) }
        if p.rows.lowerBound == lastRow { sides.insert(.bottom) }
        if p.columns.lowerBound == 0 { sides.insert(rtl ? .right : .left) }
        if p.columns.upperBound == placed.columnCount { sides.insert(rtl ? .left : .right) }
        let filled = cell.header || (striped && p.rows.lowerBound.isMultiple(of: 2))
        finalizedCells.append(InstantPageTableCellLayout(
            index: i,
            frame: frame,
            filled: filled,
            sides: sides,
            text: measuredItems[i] != nil ? cell.text : nil,
            alignment: cell.alignment,
            textWidth: CGFloat(layout[base + 5]),
            textY: textY,
            lineHeight: CGFloat(layout[base + 7]),
            baselineShift: CGFloat(layout[base + 8])
        ))
    }

    return InstantPageTableLayout(totalWidth: totalWidth, height: CGFloat(layout[0]), borderWidth: borderWidth, cells: finalizedCells, anchors: anchors)
}
