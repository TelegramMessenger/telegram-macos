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
        case "cut": cut(nil)
        case "copy": copy(nil)
        case "paste": paste(nil)
        case "selectAll": selectAll(nil)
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
    func allowsCommand(_ action: Selector) -> Bool? { allowsCommand(named: NSStringFromSelector(action)) }
    func performCommand(_ action: Selector, sender: Any?) -> Bool { performCommand(NSStringFromSelector(action), sender: sender) }
    #else
    var string: String { text(inGlobalRange: 0, documentSize) }
    func select(_ range: NSRange) { accessibilitySelect(range) }
    func paste(_ text: String) { insert(text, replacing: NSRange(location: NSNotFound, length: 0)) }
    #endif

    func performCommand(_ name: String) -> Bool { performCommand(name, sender: nil) }

    func performCommand(_ name: String, sender: Any?) -> Bool {
        switch name {
        case "cancelOperation:":
            guard hasMarkedText() else { return false }
            cancelMarkedText()
        case "undo:": effectiveUndoManager?.undo()
        case "redo:": effectiveUndoManager?.redo()
        case "copy:": copy(sender)
        case "cut:": cut(sender)
        case "paste:": paste(sender)
        case "selectAll:": selectAll(sender)
        case "toggleBoldface:": toggleBoldface(sender)
        case "toggleItalics:": toggleItalics(sender)
        case "toggleUnderline:": toggleUnderline(sender)
        case "moveLeft:": moveLeft(sender)
        case "moveRight:": moveRight(sender)
        case "moveUp:": moveUp(sender)
        case "moveDown:": moveDown(sender)
        case "moveLeftAndModifySelection:": moveLeftAndModifySelection(sender)
        case "moveRightAndModifySelection:": moveRightAndModifySelection(sender)
        case "moveUpAndModifySelection:": moveUpAndModifySelection(sender)
        case "moveDownAndModifySelection:": moveDownAndModifySelection(sender)
        case "moveWordLeft:": moveWordLeft(sender)
        case "moveWordRight:": moveWordRight(sender)
        case "moveWordLeftAndModifySelection:": moveWordLeftAndModifySelection(sender)
        case "moveWordRightAndModifySelection:": moveWordRightAndModifySelection(sender)
        case "moveToLeftEndOfLine:": moveToLeftEndOfLine(sender)
        case "moveToRightEndOfLine:": moveToRightEndOfLine(sender)
        case "moveToLeftEndOfLineAndModifySelection:": moveToLeftEndOfLineAndModifySelection(sender)
        case "moveToRightEndOfLineAndModifySelection:": moveToRightEndOfLineAndModifySelection(sender)
        case "moveToBeginningOfDocument:": moveToBeginningOfDocument(sender)
        case "moveToEndOfDocument:": moveToEndOfDocument(sender)
        case "moveToBeginningOfDocumentAndModifySelection:": moveToBeginningOfDocumentAndModifySelection(sender)
        case "moveToEndOfDocumentAndModifySelection:": moveToEndOfDocumentAndModifySelection(sender)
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
