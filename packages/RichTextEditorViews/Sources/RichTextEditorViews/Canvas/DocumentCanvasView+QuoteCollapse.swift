import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    func toggleCollapsed(box: BlockQuoteBox) {
        guard let (parentStack, index) = parentStackAndIndex(of: box),
              case .blockQuote(var bq) = box.currentBlock() else { return }
        let wasCollapsed = bq.collapsed
        bq.collapsed.toggle()
        let oldStart = box.nodeStart, oldSize = box.nodeSize
        let beforeAnchor = anchor, beforeHead = head
        let caretTouched = (beforeHead >= oldStart && beforeHead < oldStart + oldSize)
            || (beforeAnchor >= oldStart && beforeAnchor < oldStart + oldSize)
        editing {
            let newBox = BlockQuoteBox(blockQuote: bq, mapper: mapper, width: effectiveWidth)
            parentStack.boxes[index] = newBox
            recomputeSpans()
            guard caretTouched else {
                let delta = newBox.nodeSize - oldSize
                anchor = beforeAnchor < oldStart ? beforeAnchor : beforeAnchor + delta
                head = beforeHead < oldStart ? beforeHead : beforeHead + delta
                return
            }
            if wasCollapsed {
                let caret = newBox.children.boxes.first?.leafRegions().first?.globalStart ?? (newBox.nodeStart + 1)
                anchor = caret; head = caret
            } else if parentStack.boxes.indices.contains(index + 1), let next = parentStack.boxes[index + 1] as? BlockBox {
                anchor = next.textStart; head = next.textStart
            } else {
                insertBodyParagraph(in: parentStack, at: index + 1)
            }
        }
    }

    func parentStackAndIndex(of box: CanvasBlock) -> (BlockStack, Int)? {
        root.firstResultInTree { stack, index, candidate in
            candidate === box ? (stack, index) : nil
        }
    }

    func firstBlockQuoteGlyphHit(at point: CGPoint) -> BlockQuoteBox? {
        func check(_ bq: BlockQuoteBox) -> BlockQuoteBox? {
            if !bq.collapsed {
                for child in bq.children.boxes {
                    if let found = searchStack(child) { return found }
                }
            }
            let activeRect: CGRect? = bq.collapsed
                ? bq.expandGlyphRect()
                : (bq.isCollapsible ? bq.collapseGlyphRect() : nil)
            if let r = activeRect, r.insetBy(dx: -6, dy: -6).contains(point) { return bq }
            return nil
        }
        func searchStack(_ b: CanvasBlock) -> BlockQuoteBox? {
            if let bq = b as? BlockQuoteBox { return check(bq) }
            if let t = b as? TableBlockBox {
                for row in t.cells { for cell in row { for cellBox in cell.boxes { if let found = searchStack(cellBox) { return found } } } }
            }
            return nil
        }
        for b in boxes {
            if let found = searchStack(b) { return found }
        }
        return nil
    }
}
