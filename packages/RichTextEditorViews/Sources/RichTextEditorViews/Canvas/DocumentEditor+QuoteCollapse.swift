import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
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
                placeCaret(newBox.children.boxes.first?.leafRegions().first?.globalStart ?? (newBox.nodeStart + 1))
            } else if parentStack.boxes.indices.contains(index + 1), let next = parentStack.boxes[index + 1] as? BlockBox {
                placeCaret(next.textStart)
            } else {
                insertBodyParagraph(in: parentStack, at: index + 1)
            }
        }
    }

    func parentStackAndIndex(of box: CanvasBlock, includingHidden: Bool = true) -> (BlockStack, Int)? {
        root.firstResultInTree(includingTables: includingHidden, includingCollapsedQuotes: includingHidden) { stack, index, candidate in
            candidate === box ? (stack, index) : nil
        }
    }
}
