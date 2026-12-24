import Colors; import Foundation; import LoomCore; import LoomTelegram; import LoomUI; import PlatformServices
import RichTextEditorCore
import struct RichTextEditorCore.Document

@available(macOS 12, *)
protocol TextPasteboard {
    var string: String? { get set }
    var hasStrings: Bool { get }
    var richFragment: Data? { get set }
}

@available(macOS 12, *)
extension TextPasteboard {
    var richFragment: Data? { get { nil } set { } }
}

public extension PlatformPasteboardType {
    static let richTextEditorFragment = PlatformPasteboardType("org.telegram.macos.richtexteditor.fragment")
}

@available(macOS 12, *)
struct PlatformPasteboardAdapter: TextPasteboard {
    var string: String? {
        get { Platform.current.pasteboard.string(forType: .string) }
        nonmutating set {
            Platform.current.pasteboard.clearContents()
            if let newValue { Platform.current.pasteboard.setString(newValue, forType: .string) }
        }
    }
    var richFragment: Data? {
        get { Platform.current.pasteboard.data(forType: .richTextEditorFragment) }
        nonmutating set {
            if let newValue { Platform.current.pasteboard.setData(newValue, forType: .richTextEditorFragment) }
        }
    }
    var hasStrings: Bool {
        Platform.current.pasteboard.hasString
    }
}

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

    func placeCaretForContextClick(at point: NSPoint) {
        guard selFrom == selTo else { return }
        let pos = closestGlobalPosition(to: point)
        if formulaLatex(atGlobal: pos) != nil { setCaret(global: pos + 1); return }
        if pos > 0, formulaLatex(atGlobal: pos - 1) != nil { setCaret(global: pos); return }
        if isInsideTable(pos) { setCaret(global: pos); return }
        let code = root.firstResultInTree { _, _, box -> CodeBlockBox? in
            guard let code = box as? CodeBlockBox, code.frame.contains(point) else { return nil }
            return code
        }
        if let code {
            if code.leafRegions().contains(where: { pos >= $0.globalStart && pos <= $0.globalStart + $0.length }) {
                setCaret(global: pos)
            } else {
                setCaret(global: min(max(pos, code.textStart), code.textStart + code.textLength))
            }
        }
    }

    func copy(_: Any?) { copySelectionToPasteboard() }

    func cut(_: Any?) {
        copySelectionToPasteboard()
        guard selFrom < selTo else { return }
        replace(globalRange: (selFrom, selTo), withText: "")
    }

    func paste(_: Any?) { pasteFromPasteboard() }

    func selectAll(_: Any?) { selectAllText() }

    func toggleBoldface(_: Any?) { toggleBold() }
    func toggleItalics(_: Any?) { toggleItalic() }
    func toggleUnderline(_: Any?) { toggleUnderline() }

    private func selectedCellPlainText(_ stack: BlockStack, from lo: Int, to hi: Int) -> String? {
        let parts = stack.leafRegions().compactMap { region -> String? in
            if let range = region.localRange(from: lo, to: hi) { return region.text(in: range) }
            if region.length == 0, lo <= region.globalStart, region.globalStart <= hi { return "" }
            return nil
        }
        if !parts.isEmpty { return parts.joined(separator: "\n") }
        if stack.boxes.isEmpty, lo <= stack.baseOffset, stack.baseOffset < hi { return "" }
        return nil
    }

    private func plainTextWithTableBoundaries(in boxes: [CanvasBlock], from lo: Int, to hi: Int) -> String {
        boxes.map { box -> String in
            let a = max(lo, box.nodeStart), b = min(hi, box.nodeStart + box.nodeSize)
            guard a < b else { return "" }
            if let table = box as? TableBlockBox {
                return table.cells.compactMap { row -> String? in
                    let cells = row.compactMap { selectedCellPlainText($0, from: lo, to: hi) }
                    return cells.isEmpty ? nil : cells.joined(separator: "\t")
                }.joined(separator: "\n")
            }
            if let quote = box as? BlockQuoteBox, !quote.collapsed {
                return plainTextWithTableBoundaries(in: quote.children.boxes, from: lo, to: hi)
            }
            return plainTextWithQuoteBoundaries(in: box.leafRegions(), from: lo, to: hi)
        }.joined()
    }

    private func structuralTablePlainText() -> String? {
        guard let selection = tableSelection, let table = activeTable()?.box, table.id == selection.table else { return nil }
        return table.cells.enumerated().compactMap { row, cells -> String? in
            if case let .rows(range) = selection.kind, !range.contains(row) { return nil }
            let selectedCells = cells.enumerated().compactMap { column, stack -> String? in
                if case let .columns(range) = selection.kind, !range.contains(column) { return nil }
                return selectedCellPlainText(stack, from: 0, to: documentSize) ?? ""
            }
            return selectedCells.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    private func plainTextWithQuoteBoundaries(in regions: [LeafTextRegion], from lo: Int, to hi: Int) -> String {
        var result = ""
        var previous: TextNodeRef?
        for region in regions {
            guard let range = region.localRange(from: lo, to: hi) else { continue }
            if case let .quoteAuthor(id) = region.ref, previous == .pullQuote(id) {
                result += "\n"
            }
            result += region.text(in: range)
            previous = region.ref
        }
        return result
    }

    func copySelectionToPasteboard() {
        let fragment = selectedFragment()
        guard !fragment.isEmpty || selFrom < selTo else { return }
        let structural = fragment.isEmpty ? nil : structuralTablePlainText()
        pasteboard.string = structural ?? (selFrom < selTo
            ? plainTextWithTableBoundaries(in: boxes, from: selFrom, to: selTo)
            : Self.plainText(of: fragment))
        guard !fragment.isEmpty else { return }
        if let data = try? DocumentCodec.encode(Document(blocks: fragment)) {
            pasteboard.richFragment = data
        }
    }

    func pasteFromPasteboard() {
        if let withPasteContext {
            withPasteContext { insertContentFromPasteboard() }
        } else {
            insertContentFromPasteboard()
        }
    }

    private func insertContentFromPasteboard() {
        if let data = pasteboard.richFragment, let document = try? DocumentCodec.decode(data), !document.blocks.isEmpty {
            insertFragment(document.blocks, downgradeUnsupportedActions: true)
            return
        }
        if let blocks = hostPasteFragmentProvider?(), !blocks.isEmpty {
            insertFragment(blocks, downgradeUnsupportedActions: true)
            return
        }
        guard let raw = pasteboard.string else { return }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: .newlines)
        if lines.count > 1 {
            let blocks = lines.map { Block.paragraph(ParagraphBlock(id: BlockID.generate(), runs: [RichTextEditorCore.TextRun(text: $0)])) }
            insertFragment(blocks, downgradeUnsupportedActions: true)
        } else {
            replace(globalRange: (selFrom, selTo), withText: normalized)
        }
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func allowsCommand(_ action: Selector) -> Bool? {
        switch NSStringFromSelector(action) {
        case "copy:", "cut:": return selFrom != selTo
        case "paste:": return pasteboard.hasStrings
        case "selectAll:": return documentSize > 0
        case "undo:": return effectiveUndoManager?.canUndo == true
        case "redo:": return effectiveUndoManager?.canRedo == true
        default: return nil
        }
    }

    func performCommand(_ action: Selector, sender: Any?) -> Bool {
        switch NSStringFromSelector(action) {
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
