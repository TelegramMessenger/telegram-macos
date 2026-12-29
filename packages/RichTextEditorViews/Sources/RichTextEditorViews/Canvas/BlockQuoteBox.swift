import Foundation; import LoomCore; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
final class BlockQuoteBox {
    static let expandGlyphSize: CGFloat = 16
    static let expandGlyphGap: CGFloat = 6
    static let leadingInset = BlockMetrics.shared["quoteLeading"]
    static let trailingInset = BlockMetrics.shared["quoteTrailing"]

    static func previewAttributes(mapper: AttributedStringMapper) -> [NSAttributedString.Key: Any] {
        [.font: mapper.styleSheet.font(for: .body, attributes: .plain),
         .foregroundColor: mapper.appearance.defaultForeground.ink,
         .paragraphStyle: mapper.styleSheet.paragraphStyle(for: .body, attributes: .default, truncates: true).attribute]
    }

    let id: BlockID
    let mapper: AttributedStringMapper
    var collapsed: Bool { previewLayout != nil }

    var frame: CGRect = .zero
    var nodeStart: Int = 0
    private(set) var layoutWidth: CGFloat

    let children: BlockStack

    let previewLayout: BlockLayout?
    let textLayout = BlockLayout(width: 1)

    init(blockQuote: BlockQuote, mapper: AttributedStringMapper, width: CGFloat) {
        self.id = blockQuote.id
        self.mapper = mapper
        self.layoutWidth = max(width, 1)

        let inner = Self.innerWidth(width)
        let childMapper = mapper.quoteChildrenVariant()
        let stack = BlockStack(boxes: blockQuote.children.compactMap {
            makeBox(for: $0, mapper: childMapper, width: inner)
        }, nested: true)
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

    static func previewTextWidth(_ width: CGFloat) -> CGFloat {
        max(width - leadingInset - (trailingInset + expandGlyphSize + expandGlyphGap), 1)
    }

    var contentOrigin: CGPoint {
        CGPoint(x: frame.minX + Self.leadingInset, y: frame.minY + BlockBox.defaultVerticalInset)
    }

    var lineHeight: CGFloat {
        mapper.styleSheet.font(for: .body, attributes: .plain).editorLineHeight
    }
    var previewHeight: CGFloat {
        guard let layout = previewLayout else { return 0 }
        return min(layout.boundingHeight, lineHeight * BlockMetrics.shared["quoteLines"])
    }

    private var cachedChildKeys: [BlockBox.LayoutKey] = []
    private var cachedChildLayoutWidth: CGFloat = -1
    private var cachedChildLayoutOrigin: CGPoint = CGPoint(x: CGFloat.nan, y: CGFloat.nan)
    private var cachedRecomputeStart: Int = Int.min

    private func childrenMatchCache() -> Bool {
        cachedChildLayoutWidth == layoutWidth && children.boxes.elementsEqual(cachedChildKeys) { ($0 as? BlockBox)?.layoutKey == $1 }
    }

    private func layoutChildren(atContentOrigin origin: CGPoint) {
        guard !collapsed else { return }
        _ = children.layout(origin: origin, width: Self.innerWidth(layoutWidth))
        cachedChildKeys = children.boxes.compactMap { ($0 as? BlockBox)?.layoutKey }
        cachedChildLayoutWidth = cachedChildKeys.count == children.boxes.count ? layoutWidth : -1
        cachedChildLayoutOrigin = origin
    }
}

@available(macOS 12, *)
extension BlockQuoteBox: CanvasBlock {
    var nodeSize: Int { collapsed ? 3 : children.nodeSize + 2 }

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
        for child in children.boxes { child.recompute() }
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
}
