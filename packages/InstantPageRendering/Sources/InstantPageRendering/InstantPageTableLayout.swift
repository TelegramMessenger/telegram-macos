import LoomApp; import Foundation; import PlatformServices
import TelegramCore; import TelegramRust

public struct InstantPageTableCellLayout {
    public let index: Int
    public let frame: CGRect
    public let filled, imageOverflow: Bool
    public let sides: InstantPageTableSides
    public let text: RichText?
    public let alignment: TableHorizontalAlignment
    public let item: InstantPageTextItem?
    public let textWidth, textY, lineHeight, baselineShift: CGFloat
}

public struct InstantPageTableLayout {
    public let totalWidth, height, borderWidth: CGFloat
    public let cells: [InstantPageTableCellLayout]
    public let anchors: [String: CGFloat]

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

public func instantPagePreviewText(_ text: RichText, stack: InstantPageTextStyleStack, width: CGFloat, cell: Bool = false, alignment: LoomTextAlignment = .natural, lineLimit: Int = 0) -> (item: InstantPageTextItem?, overflowHeight: CGFloat?) {
    let spans = instantPageText(text, styleStack: stack, inlineButtonMaxWidth: width, isInsideTableCell: cell)
    let (item, _, size) = layoutTextItemWithString(spans, boundingWidth: width, alignment: alignment, offset: .zero, fitToWidth: true, maxNumberOfLines: lineLimit, trueLineBox: true, lineMetrics: InstantPageTextLineMetrics(styleStack: stack))
    return (item, item == nil && size.width > width + 10 ? size.height : nil)
}

public let instantPageTableCellInsets = PlatformEdgeInsets(top: 14.0, left: 12.0, bottom: 14.0, right: 12.0)
let instantPageTableBorderWidth: CGFloat = 1.0

public func layoutInstantPageTable(rtl: Bool, rows unclampedRows: [InstantPageTableRow], styleStack: InstantPageTextStyleStack, bordered: Bool, striped: Bool, boundingWidth: CGFloat, media: [EngineMedia.Id: EngineMedia], inlineCompact: Bool? = nil) -> InstantPageTableLayout {
    guard !unclampedRows.isEmpty, let placed = InstantPagePlacedTable(unclampedRows) else { return .empty }

    let insets = instantPageTableCellInsets
    let borderWidth = bordered ? instantPageTableBorderWidth : 0.0
    let inline = inlineCompact != nil
    let totalCellPadding = (insets.left + insets.right) / (inlineCompact == true ? 2 : 1)
    let cellWidthLimit = boundingWidth - totalCellPadding
    let flatCells = unclampedRows.flatMap(\.cells)

    let empty = inline ? totalCellPadding + max(1, ceil(instantPageText(.plain(" "), styleStack: styleStack).label.size.width)) : 0
    var widthInput = [Double(boundingWidth), Double(borderWidth), Double(empty)]
    for cell in flatCells {
        var minimum: CGFloat = inline ? 0 : 1
        var preferred = minimum
        if inline, let text = cell.text {
            let spans = instantPageText(text, styleStack: styleStack, isInsideTableCell: true)
            if let item = layoutTextItemWithString(spans, boundingWidth: 65535, offset: .zero, trueLineBox: true, lineMetrics: InstantPageTextLineMetrics(styleStack: styleStack)).0 {
                let natural = floor(item.effectiveWidth())
                let atom = spans.spans.reduce(CGFloat(84)) { max($0, $1.image?.size.width ?? 0, $1.formula?.rendered.size.width ?? 0) }
                minimum = min(ceil(atom), natural) + totalCellPadding
                preferred = natural + totalCellPadding
            }
        } else if let text = cell.text {
            let spans = instantPageText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding)
            func measure(minimizeWidth: Bool) -> CGFloat? {
                let item = layoutTextItemWithString(spans, boundingWidth: cellWidthLimit, offset: .zero, minimizeWidth: minimizeWidth).0
                return item.map { $0.effectiveWidth() + totalCellPadding }
            }
            minimum = measure(minimizeWidth: true) ?? minimum
            if let longest = measure(minimizeWidth: false) { preferred = max(minimum, longest) }
        }
        widthInput.append(Double(minimum))
        widthInput.append(Double(preferred))
    }
    var widths = [Double](repeating: 0.0, count: 1 + placed.columnCount)
    guard telegram_page_table_column_widths(placed.handle, widthInput, widthInput.count * 8, &widths, widths.count * 8) == TELEGRAM_RUST_DONE else {
        return .empty
    }
    let totalWidth = CGFloat(widths[0])

    var measuredItems: [(item: InstantPageTextItem?, imageOverflow: Bool)] = []
    let fieldsPerCell = 10
    var input = [inline ? (inlineCompact == true ? 4.0 : 3.0) : 5.0, Double(borderWidth), Double(placed.columnCount), widths[0], rtl ? 1.0 : 0.0]
    let widthsStart = input.count
    input.reserveCapacity(input.count + placed.columnCount + flatCells.count * fieldsPerCell)
    input.append(contentsOf: widths.dropFirst())
    var allImages: [Double] = []

    for (index, cell) in flatCells.enumerated() {
        var item: InstantPageTextItem?, overflowHeight: CGFloat?
        var images: [CGFloat] = []
        if let text = cell.text {
            let width = placed.spanWidth(input, widthsStart: widthsStart, columns: placed.cells[index].columns) - totalCellPadding - (inline ? borderWidth : 0)
            if inline {
                if width > 0 { (item, overflowHeight) = instantPagePreviewText(text, stack: styleStack, width: width, cell: true) }
            } else {
                let spans = instantPageText(text, styleStack: styleStack, boundingWidth: width)
                (item, images, _) = layoutTextItemWithString(spans, boundingWidth: width, alignment: cell.alignment.textAlignment, offset: .zero, media: media)
            }
        }
        measuredItems.append((item, overflowHeight != nil))
        let font = item.flatMap { instantPageFirstFont($0.text) }
        let spacing = item?.text.spans.first?.spacing.map { Double(Float($0)) } ?? 1.12
        input += [item == nil ? 0 : 1, Double(item?.frame.minY ?? 0), Double(item?.frame.height ?? 0),
                  Double(cell.verticalAlignment.rawValue), Double(font?.ascender ?? 0), Double(font?.descender ?? 0), spacing,
                  Double(allImages.count), Double(images.count), cell.header ? 1 : (striped ? 2 : 0)]
        allImages.append(contentsOf: images.map { Double($0) })
    }

    input.append(contentsOf: allImages)
    guard let layout = placed.layout(input, fieldsPerCell: fieldsPerCell) else {
        return .empty
    }

    var finalizedCells: [InstantPageTableCellLayout] = []
    finalizedCells.reserveCapacity(flatCells.count)
    var anchors: [String: CGFloat] = [:]
    for base in stride(from: 1, to: layout.count, by: fieldsPerCell) {
        let i = Int(layout[base])
        let flags = Int32(layout[base + 9])
        guard flags >= 0 else { continue }
        let frame = CGRect(x: layout[base + 1], y: layout[base + 2], width: layout[base + 3], height: layout[base + 4])
        let textY = CGFloat(layout[base + 6])
        let cell = flatCells[i]
        let (item, imageOverflow) = measuredItems[i]
        if let item {
            for (anchor, (lineIndex, _)) in item.anchors where anchors[anchor] == nil {
                anchors[anchor] = frame.minY + textY + item.lines[lineIndex].frame.minY
            }
        }
        finalizedCells.append(InstantPageTableCellLayout(index: i, frame: frame, filled: flags & 16 != 0, imageOverflow: imageOverflow,
            sides: InstantPageTableSides(rawValue: flags & 15), text: item != nil ? cell.text : nil, alignment: cell.alignment,
            item: inline ? item : nil, textWidth: CGFloat(layout[base + 5]),
            textY: textY, lineHeight: CGFloat(layout[base + 7]), baselineShift: CGFloat(layout[base + 8])))
    }

    return InstantPageTableLayout(totalWidth: totalWidth, height: CGFloat(layout[0]), borderWidth: borderWidth, cells: finalizedCells, anchors: anchors)
}
