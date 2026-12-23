import EditorTextGeometry
import Foundation
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class BlockQuoteBox {
    private static let geometry = EditorQuoteGeometry(verticalInset: BlockBox.defaultVerticalInset)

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

        let inner = EditorQuoteGeometry.contentWidth(width)
        let childMapper = mapper.quoteChildrenVariant()
        let stack = BlockStack(boxes: blockQuote.children.compactMap {
            makeBox(for: $0, mapper: childMapper, width: inner)
        })
        stack.verticalInsetBase = 0
        self.children = stack

        if blockQuote.collapsed {
            let previewText = EditorQuoteGeometry.previewText(blockQuote.children.map { blockPlainText($0) })
            let attrs = mapper.styleSheet.quotePreviewAttributes(foreground: mapper.appearance.defaultForeground)
            self.previewLayout = BlockLayout(text: previewText, attributes: attrs, width: EditorQuoteGeometry.previewWidth(width))
        } else {
            self.previewLayout = nil
        }
        layoutChildren(atContentOrigin: .zero)
    }

    private var contentOrigin: CGPoint { Self.geometry.contentOrigin(in: frame) }

    private var previewHeight: CGFloat {
        guard let layout = previewLayout else { return 0 }
        return EditorQuoteGeometry.previewHeight(text: layout.boundingHeight, line: mapper.styleSheet.bodyLineHeight)
    }

    var isCollapsible: Bool {
        EditorQuoteGeometry.isCollapsible(contentHeight: children.contentHeight, line: mapper.styleSheet.bodyLineHeight)
    }

    func expandGlyphRect() -> CGRect { EditorQuoteGeometry.button(in: frame) }

    func collapseGlyphRect() -> CGRect { expandGlyphRect() }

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
        _ = children.layout(origin: origin, width: EditorQuoteGeometry.contentWidth(layoutWidth))
        recordChildrenCache(origin: origin)
    }

    private func glyphPaint(rect: CGRect, pointingDown: Bool) -> LoomContextPaint {
        let path = CGMutablePath()
        path.addLines(between: EditorQuoteGeometry.chevron(in: rect, pointingDown: pointingDown))
        return .isolated([
            .fill(.ellipse(rect), .coreGraphics(StyleSheet.quoteButtonFill)),
            .stroke(.path(path), .coreGraphics(StyleSheet.quoteButtonInk), .init(width: 1.5, cap: .round, join: .round))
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
            previewLayout.setWidth(EditorQuoteGeometry.previewWidth(layoutWidth))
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
        Self.geometry.height(content: collapsed ? previewHeight : children.contentHeight)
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
            let clip = CGRect(origin: origin, size: CGSize(width: EditorQuoteGeometry.previewWidth(frame.width), height: previewHeight))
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
