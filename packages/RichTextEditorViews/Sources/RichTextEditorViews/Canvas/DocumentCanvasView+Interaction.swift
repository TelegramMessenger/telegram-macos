import AppKit

@available(macOS 12, *)
extension DocumentCanvasSession {
    func handlePointer(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown: mouseDown(with: event)
        case .leftMouseDragged: mouseDragged(with: event)
        case .leftMouseUp: mouseUp(with: event)
        default: return false
        }
        return true
    }

    func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(view)
        if event.modifierFlags.contains(.control) {
            presentContextMenu(for: event)
            return
        }
        selectedCollageTile = nil
        let p = canvasPoint(fromWindow: event.locationInWindow)
        if tableSelection != nil, let end = tableResizeKnob(at: p) {
            draggingTableKnob = end
            return
        }
        if let hit = geometricTableHandleHit(at: p) {
            selectTable(hit.kind, in: hit.box, extending: event.modifierFlags.contains(.shift))
            return
        }
        for handle in tableHandles() where handle.rect.contains(p) {
            if tableSelection?.kind != handle.kind { selectTable(handle.kind) }
            return
        }
        if event.clickCount == 1, let bq = firstBlockQuoteGlyphHit(at: p) {
            clearTableSelection()
            toggleCollapsed(box: bq)
            return
        }
        if let box = checklistBox(atCanvasPoint: p) {
            toggleChecklist(box)
            return
        }
        clearTableSelection()
        if event.clickCount == 1, handleButtonClickIfNeeded(at: p, event: event) {
            return
        }
        if event.clickCount == 1, selectFormula(atCanvasPoint: p) {
            return
        }
        let pos = closestGlobalPosition(to: p)
        switch event.clickCount {
        case 1:
            let extending = event.modifierFlags.contains(.shift)
            placeSelectionEnd(global: pos, extending: extending)
            isDraggingText = true
            textDragOrigin = extending ? nil : p
        case 2:
            selectWord(at: pos)
        default:
            selectParagraph(at: pos)
        }
    }

    func placeSelectionEnd(global pos: Int, extending: Bool) {
        if extending {
            setSelectionHead(global: pos)
        } else {
            setCaret(global: pos)
        }
    }

    func mouseDragged(with event: NSEvent) {
        let p = canvasPoint(fromWindow: event.locationInWindow)
        if let end = draggingTableKnob {
            extendTableSelection(end: end, toward: p)
            return
        }
        guard isDraggingText else { return }
        if let origin = textDragOrigin {
            if hypot(p.x - origin.x, p.y - origin.y) < 4 { return }
            textDragOrigin = nil
        }
        setSelectionHead(global: closestGlobalPosition(to: p))
    }

    func mouseUp(with _: NSEvent) {
        draggingTableKnob = nil
        isDraggingText = false
        textDragOrigin = nil
    }
}
