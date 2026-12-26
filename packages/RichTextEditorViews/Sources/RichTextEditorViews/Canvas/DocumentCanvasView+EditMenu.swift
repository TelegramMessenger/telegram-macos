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
        case "paste:": return pasteboard.hasStrings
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
        case "moveLeft:": setCaret(global: selFrom == selTo ? prevTextPosition(before: head) : selFrom)
        case "moveRight:": setCaret(global: selFrom == selTo ? nextTextPosition(after: head) : selTo)
        case "moveUp:": moveVertically(down: false)
        case "moveDown:": moveVertically(down: true)
        case "moveLeftAndModifySelection:": setSelectionHead(global: prevTextPosition(before: head))
        case "moveRightAndModifySelection:": setSelectionHead(global: nextTextPosition(after: head))
        case "moveUpAndModifySelection:": setSelectionHead(global: verticalPosition(from: head, down: false))
        case "moveDownAndModifySelection:": setSelectionHead(global: verticalPosition(from: head, down: true))
        case "moveWordLeft:": setCaret(global: tokenizer.wordBoundary(fromGlobal: head, forward: false))
        case "moveWordRight:": setCaret(global: tokenizer.wordBoundary(fromGlobal: head, forward: true))
        case "moveWordLeftAndModifySelection:": setSelectionHead(global: tokenizer.wordBoundary(fromGlobal: head, forward: false))
        case "moveWordRightAndModifySelection:": setSelectionHead(global: tokenizer.wordBoundary(fromGlobal: head, forward: true))
        case "moveToLeftEndOfLine:", "moveToBeginningOfLine:":
            setCaret(global: tokenizer.lineBoundary(fromGlobal: head, forward: false))
        case "moveToRightEndOfLine:", "moveToEndOfLine:":
            setCaret(global: tokenizer.lineBoundary(fromGlobal: head, forward: true))
        case "moveToLeftEndOfLineAndModifySelection:", "moveToBeginningOfLineAndModifySelection:":
            setSelectionHead(global: tokenizer.lineBoundary(fromGlobal: head, forward: false))
        case "moveToRightEndOfLineAndModifySelection:", "moveToEndOfLineAndModifySelection:":
            setSelectionHead(global: tokenizer.lineBoundary(fromGlobal: head, forward: true))
        case "moveToBeginningOfDocument:": setCaret(global: firstRenderableGlobal())
        case "moveToEndOfDocument:": setCaret(global: lastRenderableGlobal())
        case "moveToBeginningOfDocumentAndModifySelection:": setSelectionHead(global: firstRenderableGlobal())
        case "moveToEndOfDocumentAndModifySelection:": setSelectionHead(global: lastRenderableGlobal())
        case "insertNewline:": insertNewline(sender)
        case "deleteBackward:": deleteBackward(sender)
        case "deleteForward:": deleteForward(sender)
        case "deleteWordBackward:": deleteWordBackward(sender)
        case "insertTab:": insertTab(sender)
        case "insertBacktab:": insertBacktab(sender)
        default: return false
        }
        return true
    }
}
