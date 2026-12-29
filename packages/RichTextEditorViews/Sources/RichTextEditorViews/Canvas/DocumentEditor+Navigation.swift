import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func nextTextPosition(after pos: Int) -> Int { stepHorizontally(from: pos, forward: true) }
    func prevTextPosition(before pos: Int) -> Int { stepHorizontally(from: pos, forward: false) }

    private func stepHorizontally(from position: Int, forward: Bool) -> Int {
        if let (region, local) = leafRegion(containingGlobal: position) {
            if forward, local < region.length { return NSMaxRange(region.characterRange(at: position)) }
            if !forward, local > 0 { return region.characterRange(at: position - 1).location }
            return adjacentSlot(to: position, forward: forward) ?? position
        }
        if let media = imageBox(atGap: position)?.box {
            return forward ? media.textStart : adjacentSlot(to: position, forward: false) ?? 0
        }
        if let row = buttonRowBox(atAtom: position) {
            let first = row.nodeStart + 1
            let last = row.nodeStart + max(1, row.buttons.count)
            if forward, position < last { return position + 1 }
            if !forward, position > first { return position - 1 }
            return adjacentSlot(to: position, forward: forward) ?? position
        }
        return forward ? min(position + 1, documentSize) : max(position - 1, 0)
    }

    func isRenderablePosition(_ pos: Int) -> Bool {
        leafRegion(containingGlobal: pos) != nil || isGapPosition(pos) || buttonRowBox(atAtom: pos) != nil
    }

    public func moveCaretToEnd() {
        setCaret(global: snapToRenderable(documentSize, forward: false))
    }

    func snapToRenderable(_ pos: Int, forward: Bool) -> Int {
        let p = clampGlobal(pos)
        if isRenderablePosition(p) { return p }
        return adjacentSlot(to: p, forward: forward, snapping: true) ?? p
    }

    private func adjacentSlot(to position: Int, forward: Bool, snapping: Bool = false) -> Int? {
        var before: Int?, after: Int?
        func visit(_ first: Int, _ last: Int) {
            if last < position { before = max(before ?? last, last) }
            else if first > position { after = min(after ?? first, first) }
            else if snapping {
                before = position == last ? position : max(before ?? first, first)
                after = position == first ? position : min(after ?? last, last)
            }
        }
        for region in allLeafRegions() { visit(region.globalStart, region.globalStart + region.length) }
        for box in boxes where box is MediaBlockBox { visit(box.nodeStart, box.nodeStart) }
        forEachButtonRow { row in
            let start = row.nodeStart + 1, end = row.nodeStart + max(1, row.buttons.count)
            if snapping, (start...end).contains(position) { visit(position, position) } else { visit(start, end) }
        }
        if let next = forward ? after : before { return next }
        return snapping ? before ?? after : nil
    }

    func positionAfterTable(at index: Int) -> Int? {
        guard index + 1 < boxes.count else { return nil }
        let next = boxes[index + 1]
        if let t = next as? TableBlockBox { return t.cellTextStart(row: 0, column: 0) }
        if next is MediaBlockBox { return next.nodeStart }
        return next.textStart
    }

    func verticalPosition(from pos: Int, down: Bool) -> Int {
        if let row = buttonRowBox(atAtom: pos) ?? buttonRowBox(atBoundary: pos) {
            let target = down ? min(row.nodeStart + row.nodeSize, documentSize) : max(0, row.nodeStart - 1)
            let landed = snapToRenderable(target, forward: down)
            return buttonRowBox(atAtom: landed) === row ? pos : landed
        }
        guard let (region, local) = leafRegion(containingGlobal: pos) else { return pos }
        let caret = region.layout.caretRect(atOffset: local).offsetBy(dx: region.canvasOrigin.x, dy: region.canvasOrigin.y)
        let step = max(caret.height, 16), x = verticalGoal ?? caret.midX
        let targetY = down ? caret.maxY + step / 2 : caret.minY - step / 2
        let snapped = closestGlobalPosition(to: CGPoint(x: x, y: targetY))
        func outside(_ frame: CGRect) -> Int {
            let y = down ? frame.maxY + step / 2 : frame.minY - step / 2
            let escaped = closestGlobalPosition(to: CGPoint(x: x, y: y))
            return escaped == pos ? snapped : escaped
        }

        if let active = activeTable(at: pos) {
            let table = active.box
            let loc = (row: active.row, column: active.col)
            if snapped != pos, let snapLoc = table.cellLocation(containing: snapped), snapLoc == loc {
                return snapped
            }
            let neighborRow = down ? loc.row + 1 : loc.row - 1
            if neighborRow >= 0, neighborRow < table.rowCount, let rect = table.cellRect(row: neighborRow, column: loc.column) {
                let edgeY = down ? rect.minY + min(step / 2, rect.height / 2) : rect.maxY - min(step / 2, rect.height / 2)
                return table.cells[neighborRow][loc.column].closestPosition(toCanvasPoint: CGPoint(x: x, y: edgeY))
            }
            return outside(table.frame)
        }

        if snapped == pos, let owner = boxes.first(where: { caret.midY >= $0.frame.minY && caret.midY < $0.frame.maxY }) { return outside(owner.frame) }
        return snapped
    }

    private func atDocumentEdge(down: Bool) -> Bool {
        let here = caretRect(forGlobal: head)
        let target = verticalPosition(from: head, down: down)
        if target == head { return true }
        let there = caretRect(forGlobal: target)
        return down ? there.maxY <= here.maxY + 0.5 : there.minY >= here.minY - 0.5
    }

    private func blockIsTrapped(_ box: CanvasBlock?) -> Bool {
        guard let box = box else { return false }
        if let b = box as? BlockBox { return b.style != .body || b.listMembership != nil }
        return true
    }

    private func captionIsOnFirstLine(of box: CanvasBlock) -> Bool {
        let here = caretRect(forGlobal: head)
        let firstLine = caretRect(forGlobal: box.textStart)
        return here.minY <= firstLine.minY + 0.5
    }

    private func caretOnLastLine(of box: CanvasBlock) -> Bool {
        let textBottom = box.textOrigin.y + box.textLayout.boundingHeight
        return caretRect(forGlobal: head).maxY >= textBottom - 1.0
    }

    private func firstEditablePosition(of box: CanvasBlock) -> Int? {
        if let t = box as? TableBlockBox { return t.cellTextStart(row: 0, column: 0) }
        if box is CaptionedMediaBlock { return box.textStart }
        return nil
    }

    func moveToCell(forward: Bool) {
        guard let active = activeTable() else { return }
        let table = active.box
        let step = forward ? 1 : -1
        var row = active.row, column = active.col + step
        if column < 0 || column >= table.columnCount {
            row += step
            column = forward ? 0 : table.columnCount - 1
        }
        let target = row >= table.rowCount ? positionAfterTable(at: active.index) : table.cellTextStart(row: row, column: column)
        if let target { setCaret(global: target) }
    }

    func moveVertically(down: Bool) {
        if selFrom == selTo {
            if !down, let position = resolveBox(at: head), position.box is CaptionedMediaBlock,
               captionIsOnFirstLine(of: position.box) {
                if position.index > 0 {
                    setCaret(global: prevTextPosition(before: position.box.nodeStart))
                } else {
                    editing { insertBodyParagraph(at: 0) }
                }
                return
            }
            if blockIsTrapped(down ? boxes.last : boxes.first), atDocumentEdge(down: down) {
                editing { insertBodyParagraph(at: down ? boxes.count : 0) }
                return
            }
            if down, let position = resolveBox(at: head), position.box is BlockBox,
               position.index + 1 < boxes.count, caretOnLastLine(of: position.box),
               let entry = firstEditablePosition(of: boxes[position.index + 1]) {
                setCaret(global: entry)
                return
            }
        }
        setCaret(global: verticalPosition(from: head, down: down))
    }
}
