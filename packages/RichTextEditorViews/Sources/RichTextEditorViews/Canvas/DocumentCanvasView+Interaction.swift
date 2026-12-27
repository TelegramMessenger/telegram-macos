import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices

@available(macOS 12, *)
extension DocumentCanvasSession {
    func handlePointer(_ event: PlatformInputEvent) -> Bool {
        switch event.kind {
        case .rightMouseDown,
             .mouseDown where event.modifiers.contains(.control):
            view.window?.makeFirstResponder(view)
            presentContextMenu(for: event)
        case .mouseDown: mouseDown(with: event)
        case .mouseDragged: mouseDragged(with: event)
        case .mouseUp: mouseUp(with: event)
        default: return false
        }
        return true
    }

    func mouseDown(with event: PlatformInputEvent) {
        view.window?.makeFirstResponder(view)
        selectedCollageTile = nil
        let p = canvasPoint(fromWindow: event.locationInWindow)
        if let end = tableResizeKnob(at: p) {
            draggingTableKnob = end
            return
        }
        if let hit = geometricTableHandleHit(at: p) {
            selectTable(hit.kind, in: hit.box, extending: event.modifiers.contains(.shift))
            return
        }
        if let handle = tableHandle(at: p) {
            if tableSelection?.kind != handle { selectTable(handle) }
            return
        }
        if event.clickCount == 1, let bq = quoteToggle(at: p) {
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
            let extending = event.modifiers.contains(.shift)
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

    func mouseDragged(with event: PlatformInputEvent) {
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

    func mouseUp(with _: PlatformInputEvent) {
        draggingTableKnob = nil
        isDraggingText = false
        textDragOrigin = nil
    }
}
