import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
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

    private func forEachNavigationSpan(_ visit: (Int, Int, Bool) -> Void) {
        for region in allLeafRegions() { visit(region.globalStart, region.globalStart + region.length, false) }
        for box in boxes where box is MediaBlockBox { visit(box.nodeStart, box.nodeStart, false) }
        forEachButtonRow { row in
            visit(row.nodeStart + 1, row.nodeStart + max(1, row.buttons.count), true)
        }
    }

    private func adjacentSlot(to boundary: Int, forward: Bool) -> Int? {
        var best: Int?
        forEachNavigationSpan { first, last, _ in
            if forward {
                if first > boundary, first < best ?? Int.max { best = first }
            } else if last < boundary, last > best ?? Int.min {
                best = last
            }
        }
        return best
    }

    func isRenderablePosition(_ pos: Int) -> Bool {
        leafRegion(containingGlobal: pos) != nil || isGapPosition(pos) || buttonRowBox(atAtom: pos) != nil
    }

    func moveCaretToEnd() {
        setCaret(global: snapToRenderable(documentSize, forward: false))
    }

    func snapToRenderable(_ pos: Int, forward: Bool) -> Int {
        let p = clampGlobal(pos)
        if isRenderablePosition(p) { return p }
        var after: Int?
        var before: Int?
        func consider(_ position: Int) {
            if position >= p, position < after ?? Int.max { after = position }
            if position <= p, position > before ?? Int.min { before = position }
        }
        forEachNavigationSpan { first, last, isButtonRow in
            if isButtonRow, (first...last).contains(p) {
                consider(p)
            } else {
                consider(first)
                consider(last)
            }
        }
        return forward ? (after ?? before ?? p) : (before ?? after ?? p)
    }

    private func positionAfterTable(_ table: TableBlockBox) -> Int? {
        guard let idx = boxIndex(of: table), idx + 1 < boxes.count else { return nil }
        let next = boxes[idx + 1]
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
        let step = max(caret.height, 16)
        let targetY = down ? caret.maxY + step / 2 : caret.minY - step / 2
        let snapped = closestGlobalPosition(to: CGPoint(x: caret.midX, y: targetY))

        if let active = activeTable(at: pos) {
            let table = active.box
            let loc = (row: active.row, column: active.col)
            if snapped != pos, let snapLoc = table.cellLocation(containing: snapped), snapLoc == loc {
                return snapped
            }
            let neighborRow = down ? loc.row + 1 : loc.row - 1
            if neighborRow >= 0, neighborRow < table.rowCount, let rect = table.cellRect(row: neighborRow, column: loc.column) {
                let edgeY = down ? rect.minY + min(step / 2, rect.height / 2) : rect.maxY - min(step / 2, rect.height / 2)
                return table.cells[neighborRow][loc.column].closestPosition(toCanvasPoint: CGPoint(x: caret.midX, y: edgeY))
            }
            let escapeY = down ? table.frame.maxY + step / 2 : table.frame.minY - step / 2
            let escaped = closestGlobalPosition(to: CGPoint(x: caret.midX, y: escapeY))
            return escaped != pos ? escaped : snapped
        }

        if let (snapRegion, _) = leafRegion(containingGlobal: snapped),
           snapRegion.globalStart == region.globalStart, snapped == pos,
           let owner = boxes.first(where: { caret.midY >= $0.frame.minY && caret.midY < $0.frame.maxY }) {
            let escapeY = down ? owner.frame.maxY + step / 2 : owner.frame.minY - step / 2
            let escaped = closestGlobalPosition(to: CGPoint(x: caret.midX, y: escapeY))
            if escaped != pos { return escaped }
        }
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
        let adjacent = active.col + (forward ? 1 : -1)
        if forward ? adjacent < table.columnCount : adjacent >= 0 {
            if let position = table.cellTextStart(row: active.row, column: adjacent) { setCaret(global: position) }
        } else {
            let row = active.row + (forward ? 1 : -1)
            let column = forward ? 0 : table.columnCount - 1
            if row >= 0, row < table.rowCount {
                if let position = table.cellTextStart(row: row, column: column) { setCaret(global: position) }
            } else if forward, let exit = positionAfterTable(table) {
                setCaret(global: exit)
            }
        }
    }

}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func moveLeft(_: Any?) {
        setCaret(global: selFrom == selTo ? prevTextPosition(before: head) : selFrom)
    }
    func moveRight(_: Any?) {
        setCaret(global: selFrom == selTo ? nextTextPosition(after: head) : selTo)
    }
    func moveUp(_: Any?) { moveVertically(down: false) }
    func moveDown(_: Any?) { moveVertically(down: true) }

    private func moveVertically(down: Bool) {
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

    func moveLeftAndModifySelection(_: Any?) {
        setSelectionHead(global: prevTextPosition(before: head))
    }
    func moveRightAndModifySelection(_: Any?) {
        setSelectionHead(global: nextTextPosition(after: head))
    }
    func moveUpAndModifySelection(_: Any?) {
        setSelectionHead(global: verticalPosition(from: head, down: false))
    }
    func moveDownAndModifySelection(_: Any?) {
        setSelectionHead(global: verticalPosition(from: head, down: true))
    }

    func moveWordLeft(_: Any?) {
        setCaret(global: tokenizer.wordBoundary(fromGlobal: head, forward: false))
    }
    func moveWordRight(_: Any?) {
        setCaret(global: tokenizer.wordBoundary(fromGlobal: head, forward: true))
    }
    func moveWordLeftAndModifySelection(_: Any?) {
        setSelectionHead(global: tokenizer.wordBoundary(fromGlobal: head, forward: false))
    }
    func moveWordRightAndModifySelection(_: Any?) {
        setSelectionHead(global: tokenizer.wordBoundary(fromGlobal: head, forward: true))
    }

    func moveToLeftEndOfLine(_: Any?) {
        setCaret(global: tokenizer.lineBoundary(fromGlobal: head, forward: false))
    }
    func moveToRightEndOfLine(_: Any?) {
        setCaret(global: tokenizer.lineBoundary(fromGlobal: head, forward: true))
    }
    func moveToLeftEndOfLineAndModifySelection(_: Any?) {
        setSelectionHead(global: tokenizer.lineBoundary(fromGlobal: head, forward: false))
    }
    func moveToRightEndOfLineAndModifySelection(_: Any?) {
        setSelectionHead(global: tokenizer.lineBoundary(fromGlobal: head, forward: true))
    }

    func moveToBeginningOfDocument(_: Any?) {
        setCaret(global: firstRenderableGlobal())
    }
    func moveToEndOfDocument(_: Any?) {
        setCaret(global: lastRenderableGlobal())
    }
    func moveToBeginningOfDocumentAndModifySelection(_: Any?) {
        setSelectionHead(global: firstRenderableGlobal())
    }
    func moveToEndOfDocumentAndModifySelection(_: Any?) {
        setSelectionHead(global: lastRenderableGlobal())
    }
}
