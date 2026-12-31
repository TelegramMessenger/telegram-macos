import LoomCore; import Foundation; import PlatformServices
import TelegramCore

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

    var singleWidths: [(Int, CGFloat, CGFloat)] = []
    var spanWidths: [Range<Int>: (CGFloat, CGFloat)] = [:]
    var spanOrder: [Range<Int>] = []
    for (index, cell) in flatCells.enumerated() {
        let columns = placed.cells[index].columns
        var minimum: CGFloat = 1.0
        var preferred: CGFloat = 1.0
        if let text = cell.text {
            func measure(minimizeWidth: Bool) -> CGFloat? {
                let spans = instantPageText(text, styleStack: styleStack, boundingWidth: cellWidthLimit - totalCellPadding)
                let item = layoutTextItemWithString(spans, boundingWidth: cellWidthLimit, offset: .zero, minimizeWidth: minimizeWidth).0
                return item.map { $0.effectiveWidth() + totalCellPadding }
            }
            minimum = measure(minimizeWidth: true) ?? minimum
            if let longest = measure(minimizeWidth: false) { preferred = max(minimum, longest) }
        }
        if columns.count > 1 {
            if let span = spanWidths[columns] {
                spanWidths[columns] = (max(span.0, minimum), max(span.1, preferred))
            } else {
                spanOrder.append(columns)
                spanWidths[columns] = (minimum, preferred)
            }
        } else {
            singleWidths.append((columns.lowerBound, minimum, preferred))
        }
    }

    let orderedSpans = spanOrder.map { ($0, spanWidths[$0]!.0, spanWidths[$0]!.1) }
    guard let sized = placed.readerColumnWidths(cells: singleWidths, spans: orderedSpans, boundingWidth: boundingWidth, borderWidth: borderWidth) else {
        return .empty
    }
    let columnWidths = sized.columns
    let totalWidth = sized.totalWidth

    var measuredItems: [InstantPageTextItem?] = []
    measuredItems.reserveCapacity(flatCells.count)
    var hasAdditional: [Bool] = []
    hasAdditional.reserveCapacity(flatCells.count)
    var specs: [Double] = []
    specs.reserveCapacity(flatCells.count * 9)
    var allImages: [Double] = []

    for (index, cell) in flatCells.enumerated() {
        var item: InstantPageTextItem?
        var images: [CGFloat] = []
        if let text = cell.text {
            let width = placed.spanWidth(columnWidths, columns: placed.cells[index].columns) - totalCellPadding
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
            specs.append(1.0)
            specs.append(Double(item.frame.minY))
            specs.append(Double(item.frame.height))
            specs.append(alignment)
            specs.append(Double(font?.ascender ?? 0.0))
            specs.append(Double(font?.descender ?? 0.0))
            specs.append(spacing)
        } else {
            specs.append(contentsOf: [0.0, 0.0, 0.0, alignment, 0.0, 0.0, 1.12])
        }
        specs.append(Double(imageStart))
        specs.append(Double(images.count))
    }

    guard let laid = placed.layoutReader(columnWidths: columnWidths, borderWidth: borderWidth, totalWidth: totalWidth, rtl: rtl, specs: specs, images: allImages) else {
        return .empty
    }

    var finalizedCells: [InstantPageTableCellLayout] = []
    finalizedCells.reserveCapacity(flatCells.count)
    var anchors: [String: (CGFloat, Bool)] = [:]
    let lastRow = unclampedRows.count - 1
    for entry in laid.frames {
        let i = entry.cell
        guard measuredItems[i] != nil || hasAdditional[i] else { continue }
        let cell = flatCells[i]
        let p = placed.cells[i]
        if let item = measuredItems[i] {
            for (anchor, (lineIndex, empty)) in item.anchors where anchors[anchor] == nil {
                anchors[anchor] = (entry.frame.minY + entry.textY + item.lines[lineIndex].frame.minY, empty)
            }
        }
        var sides: InstantPageTableSides = []
        if p.rows.lowerBound == 0 { sides.insert(.top) }
        if p.rows.lowerBound == lastRow { sides.insert(.bottom) }
        if p.columns.lowerBound == 0 { sides.insert(.left) }
        if p.columns.upperBound == placed.columnCount { sides.insert(.right) }
        if rtl {
            let hasLeft = sides.contains(.left), hasRight = sides.contains(.right)
            if hasLeft != hasRight {
                if hasLeft { sides.remove(.left); sides.insert(.right) } else { sides.remove(.right); sides.insert(.left) }
            }
        }
        let filled = cell.header || (striped && p.rows.lowerBound.isMultiple(of: 2))
        finalizedCells.append(InstantPageTableCellLayout(
            index: i,
            frame: entry.frame,
            filled: filled,
            sides: sides,
            text: measuredItems[i] != nil ? cell.text : nil,
            alignment: cell.alignment,
            textWidth: entry.textWidth,
            textY: entry.textY,
            lineHeight: entry.lineHeight,
            baselineShift: entry.baselineShift
        ))
    }

    return InstantPageTableLayout(totalWidth: totalWidth, height: laid.height, borderWidth: borderWidth, cells: finalizedCells, anchors: anchors)
}
