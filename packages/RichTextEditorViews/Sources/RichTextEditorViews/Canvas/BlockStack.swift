import CoreGraphics
import Foundation
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
final class BlockStack {
    var boxes: [CanvasBlock]
    private(set) var baseOffset: Int = 0
    private(set) var contentHeight: CGFloat = 0

    init(boxes: [CanvasBlock] = []) { self.boxes = boxes }

    @discardableResult
    func recompute(baseOffset: Int) -> Int {
        self.baseOffset = baseOffset
        var pos = baseOffset
        for box in boxes {
            box.nodeStart = pos + 1
            pos += box.nodeSize
        }
        return pos - baseOffset
    }

    private static let framedNeighborMargin: CGFloat = 8

    private static func isFramedAtom(_ box: CanvasBlock) -> Bool {
        box is CodeBlockBox || box is TableBlockBox || box is PullQuoteBox || box is BlockQuoteBox || box is ButtonRowBox
    }

    var verticalInsetBase: CGFloat = BlockBox.defaultVerticalInset

    private func facingInset(of box: BlockBox, toward neighbor: CanvasBlock?) -> CGFloat {
        let base = verticalInsetBase
        if let n = neighbor, BlockStack.isFramedAtom(n) { return base + BlockStack.framedNeighborMargin }
        guard let n = neighbor as? BlockBox else { return base }
        if box.listMembership != nil && n.listMembership != nil { return 0 }
        if box.isTextParagraph && n.isTextParagraph { return base / 2 }
        return base
    }

    private func bareGapAbove(_ i: Int) -> CGFloat {
        guard i > 0, BlockStack.isFramedAtom(boxes[i - 1]), BlockStack.isFramedAtom(boxes[i]) else { return 0 }
        if boxes[i - 1] is ButtonRowBox, boxes[i] is ButtonRowBox { return verticalInsetBase }
        return verticalInsetBase + BlockStack.framedNeighborMargin
    }

    var currentHeight: CGFloat {
        var total: CGFloat = 0
        for i in boxes.indices {
            total += bareGapAbove(i)
            total += boxes[i].height
        }
        return total
    }

    @discardableResult
    func layout(origin: CGPoint, width: CGFloat) -> CGFloat {
        var y = origin.y
        for i in boxes.indices {
            let box = boxes[i]
            if let b = box as? BlockBox {
                let prev: CanvasBlock? = i > 0 ? boxes[i - 1] : nil
                let next: CanvasBlock? = i + 1 < boxes.count ? boxes[i + 1] : nil
                b.topInset = facingInset(of: b, toward: prev)
                b.bottomInset = facingInset(of: b, toward: next)
            }
            box.setWidth(width)
            y += bareGapAbove(i)
            let h = box.height
            box.frame = CGRect(x: origin.x, y: y, width: width, height: h)
            y += h
        }
        contentHeight = y - origin.y
        return contentHeight
    }

    private func partitionIndex(upTo end: Int, while precedes: (CanvasBlock) -> Bool) -> Int {
        var lower = 0
        var upper = end
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if precedes(boxes[middle]) {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower
    }

    func lastNodeIndex(startingAtOrBefore position: Int) -> Int? {
        let end = partitionIndex(upTo: boxes.count) { $0.nodeStart <= position }
        return end > 0 ? end - 1 : nil
    }

    func firstResultInTree<Result>(includingTables: Bool = true, includingCollapsedQuotes: Bool = true,
                                   _ visit: (BlockStack, Int, CanvasBlock) -> Result?) -> Result? {
        for (index, box) in boxes.enumerated() {
            if let result = visit(self, index, box) { return result }
            if let quote = box as? BlockQuoteBox, includingCollapsedQuotes || !quote.collapsed,
               let result = quote.children.firstResultInTree(includingTables: includingTables,
                                                             includingCollapsedQuotes: includingCollapsedQuotes, visit) {
                return result
            }
            if includingTables, let table = box as? TableBlockBox {
                for row in table.cells {
                    for cell in row {
                        if let result = cell.firstResultInTree(includingCollapsedQuotes: includingCollapsedQuotes, visit) {
                            return result
                        }
                    }
                }
            }
        }
        return nil
    }

    func containsTextLayout(where matches: (BlockLayout) -> Bool) -> Bool {
        boxes.contains { box in
            switch box {
            case let paragraph as BlockBox:
                return matches(paragraph.layout)
            case let table as TableBlockBox:
                return table.cells.contains { $0.contains { $0.containsTextLayout(where: matches) } }
            case let quote as BlockQuoteBox:
                return !quote.collapsed && quote.children.containsTextLayout(where: matches)
            default:
                return box.leafRegions().contains { matches($0.layout) }
            }
        }
    }

    func forEachVisibleTextLayout(_ visit: (BlockLayout, Int, TextNodeRef, CGPoint) -> Void) {
        for box in boxes {
            switch box {
            case let paragraph as BlockBox:
                visit(paragraph.layout, paragraph.globalStart, .paragraph(paragraph.id), paragraph.textOrigin)
            case let table as TableBlockBox:
                for row in table.cells {
                    for cell in row { cell.forEachVisibleTextLayout(visit) }
                }
            case let quote as BlockQuoteBox:
                if !quote.collapsed { quote.children.forEachVisibleTextLayout(visit) }
            default:
                for region in box.leafRegions() {
                    visit(region.layout, region.globalStart, region.ref, region.canvasOrigin)
                }
            }
        }
    }

    func leafRegions() -> [LeafTextRegion] { boxes.flatMap { $0.leafRegions() } }
    func contextualPaint() -> [LoomContextPaint] { boxes.flatMap { $0.contextualPaint() } }

    func visibleRange(in dirtyRect: NSRect) -> Range<Int> {
        let start = partitionIndex(upTo: boxes.count) { $0.frame.maxY < dirtyRect.minY }
        var end = start
        while end < boxes.count && boxes[end].frame.minY <= dirtyRect.maxY {
            end += 1
        }
        return start..<end
    }

    func contextualPaint(in viewport: CGRect) -> [LoomContextPaint] {
        visibleRange(in: viewport).map { index in
            let box = boxes[index]
            let frame = CGRect(x: viewport.minX, y: box.frame.minY, width: viewport.width, height: box.frame.height)
            return .culled(frame, box.contextualPaint())
        }
    }

    func closestPosition(toCanvasPoint point: CGPoint) -> Int {
        guard !boxes.isEmpty else { return baseOffset }
        let index = partitionIndex(upTo: boxes.count - 1) { !(point.y < $0.frame.maxY) }
        return boxes[index].closestPosition(toCanvasPoint: point)
    }
}
