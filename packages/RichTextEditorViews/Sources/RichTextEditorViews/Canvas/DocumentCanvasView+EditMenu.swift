import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
public struct RichTextEditorMenuRequest {
    public static let document = "rich.editor.menu"
    public static var bundle: Bundle { .module }

    public let facts: Value
    public let event: PlatformInputEvent
    public let pick: (String) -> Void
}

@available(macOS 12, *)
private struct EditMenuFacts: LoomEncodableRecord {
    let kind = "edit"
    let selection: Bool
    let canLookUp = Platform.current.application.canShowDefinition
    let canShare = Platform.current.sharing.isAvailable
    let canPaste: Bool
    let hasText: Bool
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func presentContextMenu(for event: PlatformInputEvent) {
        if tableSelection != nil {
            guard let facts = tableMenuFacts() else { return }
            presentMenu(facts, event: event) { [weak self] id in self?.performTableMenuAction(id) }
            return
        }

        let pointInWindow = event.locationInWindow
        let p = canvasPoint(fromWindow: pointInWindow)
        placeCaretForContextClick(at: p)

        if let handler = contextMenuRequested {
            if handler(p, mediaContext(atCanvasPoint: p), selFrom != selTo, event) { return }
        }

        let facts = EditMenuFacts(selection: selFrom != selTo, canPaste: pasteboard.hasStrings, hasText: documentSize > 0)
        presentMenu(facts, event: event) { [weak self] id in self?.performEditMenuAction(id, at: pointInWindow) }
    }

    func presentMenu(_ facts: any LoomValueConvertible, event: PlatformInputEvent, pick: @escaping (String) -> Void) {
        menuPresenter?(RichTextEditorMenuRequest(facts: facts.loomValue, event: event, pick: pick))
    }

    func performEditMenuAction(_ id: String, at pointInWindow: CGPoint) {
        switch id {
        case "cut": cut()
        case "copy": copy(nil)
        case "paste": paste(nil)
        case "selectAll": selectAllText()
        case "bold": toggleBold()
        case "italic": toggleItalic()
        case "underline": toggleUnderline()
        case "lookUp": lookUpSelection()
        case "share": shareSelection(at: pointInWindow)
        default: break
        }
    }

    func handleButtonClickIfNeeded(at point: CGPoint, event: PlatformInputEvent? = nil) -> Bool {
        if let row = firstButtonRow({ $0.hitsMenuButton(atCanvasPoint: point) ? $0 : nil }) {
            if let event = event ?? Platform.current.input.currentEvent { presentButtonRowMenu(for: row, event: event) }
            return true
        }

        guard let buttonEditRequested else { return false }

        let hit = firstButtonRow { row -> (ButtonRowBox, Int)? in
            guard let index = row.pillIndex(atCanvasPoint: point), row.buttons.indices.contains(index) else { return nil }
            return (row, index)
        }
        if let (row, index) = hit {
            setCaret(global: row.nodeStart + 1 + index)
            let rowID = row.id
            let clicked = row.buttons[index]
            buttonEditRequested(clicked, true) { [weak self] updated in
                guard let self, let liveRow = self.buttonRowBox(withID: rowID),
                      let live = self.liveIndex(of: clicked, clickedAt: index, in: liveRow) else { return }
                self.editing {
                    if updated == nil {
                        self.deleteButtonPill(row: liveRow, index: live)
                    } else {
                        liveRow.replaceButton(at: live, with: updated)
                        self.recomputeSpans()
                    }
                }
            }
            return true
        }

        guard let (attachment, position) = inlineButton(atCanvasPoint: point) else { return false }
        setCaret(global: position + 1)
        let clicked = attachment.button
        buttonEditRequested(clicked, false) { [weak self] updated in
            self?.replaceInlineButton(at: position, matching: clicked, with: updated)
        }
        return true
    }

    func presentButtonRowMenu(for row: ButtonRowBox, event: PlatformInputEvent) {
        let rowID = row.id
        let alignments: [ButtonRowAlignment: String] = [.justify: "justify", .left: "left", .center: "center", .right: "right"]
        let facts = ["kind": "buttonRow", "alignment": alignments[row.alignment] ?? "justify"]
        presentMenu(facts, event: event) { [weak self] id in
            guard let self else { return }
            switch id {
            case "add": self.requestNewButton(forRow: rowID)
            case "delete": self.deleteButtonRow(rowID: rowID)
            default:
                if let alignment = alignments.first(where: { $0.value == id })?.key {
                    self.setButtonRowAlignment(rowID: rowID, alignment)
                }
            }
        }
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func allowsCommand(named name: String) -> Bool? {
        switch name {
        case "copy:", "cut:": return selFrom != selTo
        case "paste:": return pasteboard.hasStrings || hostPasteFallback != nil
        case "selectAll:": return documentSize > 0
        case "undo:": return effectiveUndoManager?.canUndo == true
        case "redo:": return effectiveUndoManager?.canRedo == true
        default: return nil
        }
    }

    #if os(macOS) && !LOOM_PORTABLE
    public func allowsCommand(_ action: Selector) -> Bool? { allowsCommand(named: NSStringFromSelector(action)) }
    public func performCommand(_ action: Selector, sender: Any?) -> Bool { performCommand(NSStringFromSelector(action), sender: sender) }
    #else
    public var string: String { text(inGlobalRange: 0, documentSize) }
    public func select(_ range: NSRange) { accessibilitySelect(range) }
    public func paste(_ text: String) { insert(text, replacing: NSRange(location: NSNotFound, length: 0)) }
    #endif

    public func performCommand(_ name: String) -> Bool { performCommand(name, sender: nil) }

    func performCommand(_ name: String, sender: Any?) -> Bool {
        let isVertical = name.contains("Up") || name.contains("Down")
        if isVertical { layoutSubtreeIfNeeded() }
        let goal = isVertical ? verticalGoal ?? caretRect(forGlobal: head).midX : nil
        defer { verticalGoal = goal }
        switch name {
        case "cancelOperation:":
            guard hasMarkedText() else { return false }
            cancelMarkedText()
        case "undo:": effectiveUndoManager?.undo()
        case "redo:": effectiveUndoManager?.redo()
        case "copy:": copy(sender)
        case "cut:": cut()
        case "paste:": paste(sender)
        case "selectAll:": selectAllText()
        case "toggleBoldface:": toggleBold()
        case "toggleItalics:": toggleItalic()
        case "toggleUnderline:": toggleUnderline()
        case "moveUp:": moveVertically(down: false)
        case "moveDown:": moveVertically(down: true)
        case "insertNewline:": insertNewline(sender)
        case "deleteBackward:": deleteBackward(sender)
        case "deleteForward:": deleteForward(sender)
        case "insertTab:": insertTab(sender)
        case "insertBacktab:": insertBacktab(sender)
        default:
            let movement = name.replacingOccurrences(of: "AndModifySelection:", with: ":").replacingOccurrences(of: "delete", with: "move")
            guard let target = self.target(of: movement, extending: name.hasSuffix("AndModifySelection:")) else { return false }
            if name.hasPrefix("delete") { delete(to: target, forward: name.hasSuffix("Forward:") || name.hasPrefix("deleteToEnd")) }
            else if name.hasSuffix("AndModifySelection:") { setSelectionHead(global: target) }
            else { setCaret(global: target) }
        }
        return true
    }

    private func target(of movement: String, extending: Bool) -> Int? {
        let collapses = !extending && selFrom != selTo
        switch movement {
        case "moveLeft:": return collapses ? selFrom : prevTextPosition(before: head)
        case "moveRight:": return collapses ? selTo : nextTextPosition(after: head)
        case "moveUp:", "moveDown:": return verticalPosition(from: head, down: movement == "moveDown:")
        case "pageUp:", "pageDown:": return pagePosition(down: movement == "pageDown:")
        case "moveWordLeft:", "moveWordBackward:": return tokenizer.wordBoundary(fromGlobal: head, forward: false)
        case "moveWordRight:", "moveWordForward:": return tokenizer.wordBoundary(fromGlobal: head, forward: true)
        case "moveToLeftEndOfLine:", "moveToBeginningOfLine:": return tokenizer.lineBoundary(fromGlobal: head, forward: false)
        case "moveToRightEndOfLine:", "moveToEndOfLine:": return tokenizer.lineBoundary(fromGlobal: head, forward: true)
        case "moveParagraphBackward:":
            guard let region = allLeafRegions().last(where: { $0.globalStart < head }) else { return firstRenderableGlobal() }
            return region.globalStart + region.line(at: head - region.globalStart - 1).start
        case "moveToNextParagraph:":
            if let (region, local) = leafRegion(containingGlobal: head), case let line = region.line(at: local), line.next > line.end {
                return region.globalStart + line.next
            }
            return allLeafRegions().first { $0.globalStart > head }?.globalStart ?? lastRenderableGlobal()
        case "moveToBeginningOfDocument:": return firstRenderableGlobal()
        case "moveToEndOfDocument:": return lastRenderableGlobal()
        default: return nil
        }
    }

    private func pagePosition(down: Bool) -> Int {
        let caret = caretRect(forGlobal: head), distance = max(caret.height, visibleRect.height - caret.height)
        let y = caret.midY + (down ? distance : -distance)
        guard (0..<documentHeight).contains(y) else { return down ? lastRenderableGlobal() : firstRenderableGlobal() }
        return closestGlobalPosition(to: CGPoint(x: verticalGoal ?? caret.midX, y: y))
    }
}
