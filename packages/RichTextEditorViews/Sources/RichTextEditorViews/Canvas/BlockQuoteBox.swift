import AppKit
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class BlockQuoteBox {
    static let maxPreviewLines: Int = 3
    static let expandGlyphSize: CGFloat = 16
    static let expandGlyphGap: CGFloat = 6
    static let leadingInset: CGFloat = 16
    static let trailingInset: CGFloat = 8

    static func previewAttributes(mapper: AttributedStringMapper) -> [NSAttributedString.Key: Any] {
        let base = mapper.styleSheet.paragraphStyle(for: .body, attributes: .default)
        let ps = (base.mutableCopy() as! NSMutableParagraphStyle)
        ps.lineBreakMode = .byTruncatingTail
        return [.font: mapper.styleSheet.font(for: .body, attributes: .plain),
                .foregroundColor: mapper.appearance.defaultForeground,
                .paragraphStyle: ps]
    }

    let id: BlockID
    let mapper: AttributedStringMapper
    var collapsed: Bool { previewLayout != nil }

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    private(set) var layoutWidth: CGFloat

    let children: BlockStack

    private let previewLayout: BlockLayout?
    private let emptyLayout = BlockLayout(width: 1)

    init(blockQuote: BlockQuote, mapper: AttributedStringMapper, width: CGFloat) {
        self.id = blockQuote.id
        self.mapper = mapper
        self.layoutWidth = max(width, 1)

        let inner = Self.innerWidth(width)
        let childMapper = mapper.quoteChildrenVariant()
        let stack = BlockStack(boxes: blockQuote.children.compactMap {
            makeBox(for: $0, mapper: childMapper, width: inner)
        })
        stack.verticalInsetBase = 0
        self.children = stack

        if blockQuote.collapsed {
            let joined = blockQuote.children.map { blockPlainText($0) }.joined(separator: "\n")
            let previewText = joined.replacingOccurrences(of: "\n", with: " ")
            let attrs = BlockQuoteBox.previewAttributes(mapper: mapper)
            self.previewLayout = BlockLayout(text: previewText, attributes: attrs, width: Self.previewTextWidth(width))
        } else {
            self.previewLayout = nil
        }
        layoutChildren(atContentOrigin: .zero)
    }

    private static func innerWidth(_ width: CGFloat) -> CGFloat {
        max(width - leadingInset - trailingInset, 1)
    }

    private static func previewTextWidth(_ width: CGFloat) -> CGFloat {
        max(width - leadingInset - (trailingInset + expandGlyphSize + expandGlyphGap), 1)
    }

    private var contentOrigin: CGPoint {
        CGPoint(x: frame.minX + Self.leadingInset, y: frame.minY + BlockBox.defaultVerticalInset)
    }

    private var lineHeight: CGFloat {
        let font = mapper.styleSheet.font(for: .body, attributes: .plain)
        return font.ascender - font.descender + font.leading
    }
    private var previewHeight: CGFloat {
        guard let layout = previewLayout else { return 0 }
        return min(layout.boundingHeight, lineHeight * CGFloat(BlockQuoteBox.maxPreviewLines))
    }

    var isCollapsible: Bool {
        children.contentHeight > CGFloat(BlockQuoteBox.maxPreviewLines) * lineHeight
    }

    func expandGlyphRect() -> CGRect {
        CGRect(x: frame.maxX - 4 - BlockQuoteBox.expandGlyphSize,
               y: frame.minY + 4,
               width: BlockQuoteBox.expandGlyphSize, height: BlockQuoteBox.expandGlyphSize)
    }

    func collapseGlyphRect() -> CGRect {
        expandGlyphRect()
    }

    private struct ChildBlockKey: Equatable {
        let objectID: ObjectIdentifier
        let contentVersion: UInt64
        let style: ParagraphStyleName
        let list: ListMembership?
        let paragraph: ParagraphAttributes
    }

    private var cachedChildKeys: [ChildBlockKey] = []
    private var cachedChildLayoutWidth: CGFloat = -1
    private var cachedChildLayoutOrigin: CGPoint = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    private var cachedRecomputeStart: Int = Int.min
    private var cachedNodeSize: Int = 0

    private func childrenMatchCache() -> Bool {
        guard cachedChildLayoutWidth == layoutWidth,
              children.boxes.count == cachedChildKeys.count else {
            return false
        }
        for i in children.boxes.indices {
            guard let block = children.boxes[i] as? BlockBox else { return false }
            let expected = cachedChildKeys[i]
            if expected.objectID != ObjectIdentifier(block)
                || expected.contentVersion != block.layout.contentVersion
                || expected.style != block.style
                || expected.list != block.listMembership
                || expected.paragraph != block.paragraphAttributes {
                return false
            }
        }
        return true
    }

    private func recordChildrenCache(origin: CGPoint) {
        var nextKeys: [ChildBlockKey] = []
        nextKeys.reserveCapacity(children.boxes.count)
        var total = 0
        for box in children.boxes {
            guard let block = box as? BlockBox else {
                cachedChildLayoutWidth = -1
                cachedChildKeys = []
                return
            }
            nextKeys.append(ChildBlockKey(
                objectID: ObjectIdentifier(block),
                contentVersion: block.layout.contentVersion,
                style: block.style,
                list: block.listMembership,
                paragraph: block.paragraphAttributes
            ))
            total += block.nodeSize
        }
        cachedChildKeys = nextKeys
        cachedChildLayoutWidth = layoutWidth
        cachedChildLayoutOrigin = origin
        cachedNodeSize = total + 2
    }

    private func layoutChildren(atContentOrigin origin: CGPoint) {
        guard !collapsed else { return }
        _ = children.layout(origin: origin, width: Self.innerWidth(layoutWidth))
        recordChildrenCache(origin: origin)
    }

    private func glyphPaint(rect: CGRect, pointingDown: Bool) -> LoomContextPaint {
        let width = rect.width
        let dy: CGFloat = pointingDown ? rect.height * 0.12 : -rect.height * 0.12
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX - width * 0.2, y: rect.midY - dy / 2))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.midY + dy / 2 + dy))
        path.addLine(to: CGPoint(x: rect.midX + width * 0.2, y: rect.midY - dy / 2))
        return .isolated([
            .fill(.ellipse(rect), .coreGraphics(NSColor.systemBlue.withAlphaComponent(0.15).cgColor)),
            .stroke(.path(path), .coreGraphics(NSColor.systemBlue.cgColor), .init(width: 1.5, cap: .round, join: .round))
        ])
    }
}

@available(macOS 12, *)
extension BlockQuoteBox: CanvasBlock {
    var nodeSize: Int {
        if collapsed { return 3 }
        if childrenMatchCache() { return cachedNodeSize }
        return children.boxes.reduce(0) { $0 + $1.nodeSize } + 2
    }

    func setWidth(_ width: CGFloat) {
        let clamped = max(width, 1)
        if let previewLayout {
            guard clamped != layoutWidth else { return }
            layoutWidth = clamped
            previewLayout.setWidth(Self.previewTextWidth(layoutWidth))
        } else {
            let origin = contentOrigin
            if clamped == layoutWidth && childrenMatchCache() && cachedChildLayoutOrigin == origin {
                return
            }
            layoutWidth = clamped
            layoutChildren(atContentOrigin: origin)
        }
    }

    var height: CGFloat {
        let inset = BlockBox.defaultVerticalInset
        return inset + (collapsed ? previewHeight : children.contentHeight) + inset
    }

    func recompute() {
        if collapsed { return }
        let origin = contentOrigin
        let geometryMatches = childrenMatchCache() && cachedChildLayoutOrigin == origin
        if geometryMatches && cachedRecomputeStart == nodeStart {
            return
        }
        children.recompute(baseOffset: nodeStart)
        if !geometryMatches {
            layoutChildren(atContentOrigin: origin)
        }
        cachedRecomputeStart = nodeStart
        for case let nested as BlockQuoteBox in children.boxes { nested.recompute() }
        for case let t as TableBlockBox in children.boxes { t.recompute() }
    }

    func currentBlock() -> Block {
        .blockQuote(BlockQuote(id: id,
                               children: children.boxes.map { $0.currentBlock() },
                               collapsed: collapsed))
    }

    func leafRegions() -> [LeafTextRegion] {
        collapsed ? [] : children.leafRegions()
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        collapsed ? nodeStart : children.closestPosition(toCanvasPoint: point)
    }

    func contextualPaint() -> [LoomContextPaint] {
        if let layout = previewLayout {
            let origin = contentOrigin
            let clip = CGRect(origin: origin, size: CGSize(width: Self.previewTextWidth(frame.width), height: previewHeight))
            return [.clipped(.rect(clip), [layout.textPaint(at: origin)]), glyphPaint(rect: expandGlyphRect(), pointingDown: true)]
        }
        let content = children.contextualPaint()
        if isCollapsible { return content + [glyphPaint(rect: collapseGlyphRect(), pointingDown: false)] }
        return content
    }

    var textLayout: BlockLayout { emptyLayout }
    var textStart: Int { nodeStart }
    var textLength: Int { 0 }
    var textOrigin: CGPoint { frame.origin }
}
