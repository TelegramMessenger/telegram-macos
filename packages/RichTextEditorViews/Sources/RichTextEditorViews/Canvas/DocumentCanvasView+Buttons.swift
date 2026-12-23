import Colors; import Foundation; import LoomCore; import LoomUI; import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentCanvasSession {
    func buttonRowBox(atAtom pos: Int) -> ButtonRowBox? {
        buttonRowPill(at: pos)?.box
    }

    func buttonRow(containing pos: Int) -> ButtonRowBox? {
        var stack = root
        while let index = stack.lastNodeIndex(startingAtOrBefore: pos) {
            let box = stack.boxes[index]
            if let row = box as? ButtonRowBox {
                return pos < row.nodeStart + row.nodeSize ? row : nil
            }
            guard let quote = box as? BlockQuoteBox, !quote.collapsed else { return nil }
            stack = quote.children
        }
        return nil
    }

    func buttonRowPill(at pos: Int) -> (box: ButtonRowBox, index: Int)? {
        guard let row = buttonRow(containing: pos), pos > row.nodeStart, pos < row.nodeStart + row.nodeSize - 1 else { return nil }
        return (row, pos - row.nodeStart - 1)
    }

    func lastButtonPill(in lo: Int, _ hi: Int) -> (box: ButtonRowBox, index: Int)? {
        var result: (box: ButtonRowBox, index: Int)?
        forEachButtonRow { row in
            let first = row.nodeStart + 1
            let last = min(hi, row.nodeStart + max(1, row.buttons.count))
            if last >= max(lo, first) { result = (row, last - first) }
        }
        return result
    }

    func buttonRowBox(atBoundary pos: Int) -> ButtonRowBox? {
        guard let row = buttonRow(containing: pos) else { return nil }
        return pos == row.nodeStart || pos == row.nodeStart + row.nodeSize - 1 ? row : nil
    }

    func forEachButtonRow(_ visit: (ButtonRowBox) -> Void) {
        func walk(_ stack: BlockStack) {
            for box in stack.boxes {
                if let row = box as? ButtonRowBox {
                    visit(row)
                } else if let quote = box as? BlockQuoteBox, !quote.collapsed {
                    walk(quote.children)
                }
            }
        }
        walk(root)
    }

    private func firstButtonRow<Result>(_ match: (ButtonRowBox) -> Result?) -> Result? {
        root.firstResultInTree(includingTables: false, includingCollapsedQuotes: false) { _, _, box in
            (box as? ButtonRowBox).flatMap(match)
        }
    }

    private func owningStack(ofButtonRow row: ButtonRowBox) -> (stack: BlockStack, index: Int)? {
        root.firstResultInTree(includingTables: false, includingCollapsedQuotes: false) { stack, index, box in
            box === row ? (stack, index) : nil
        }
    }

    func deleteButtonPill(row: ButtonRowBox, index: Int) {
        guard let (stack, boxIndex) = owningStack(ofButtonRow: row) else { return }

        if row.buttons.count <= 1 {
            removeButtonRow(row, from: stack, at: boxIndex)
            return
        }

        row.replaceButton(at: index, with: nil)
        recomputeSpans()
        let remaining = max(1, row.buttons.count)
        let landing = row.nodeStart + 1 + min(index, remaining - 1)
        anchor = landing; head = landing
    }

    func deleteButtonPillIfNeeded() -> Bool {
        let pill: (box: ButtonRowBox, index: Int)?
        if selFrom == selTo {
            pill = buttonRowPill(at: selTo)
            if pill == nil, buttonRowBox(atBoundary: selTo) != nil {
                let caret = snapToRenderable(selTo, forward: false)
                if caret != selTo { setCaret(global: caret) }
                return true
            }
        } else {
            guard selFrom >= prevTextPosition(before: selTo) else { return false }
            pill = lastButtonPill(in: selFrom, selTo)
        }
        guard let pill else { return false }
        editing { deleteButtonPill(row: pill.box, index: pill.index) }
        return true
    }

    func buttonRowBox(withID id: BlockID) -> ButtonRowBox? {
        firstButtonRow { $0.id == id ? $0 : nil }
    }

    func insertButtonRow(with button: ButtonRef = ButtonRef(label: [], action: .url(""))) {
        guard canInsertButtonRow else { return }
        editing {
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            guard let active = activeStack(at: head), active.box is BlockBox else { return }
            let model = ButtonRowBlock(id: BlockID.generate(),
                                       buttons: [button],
                                       alignment: .justify)
            let rowBox = ButtonRowBox(row: model, mapper: mapper, width: effectiveWidth)
            insertBox(rowBox, in: active.stack, at: active.index, offset: active.local, replacingEmptyParagraph: true)
            let caret = rowBox.nodeStart + 1
            anchor = caret; head = caret
        }
    }

    var canInsertButtonRow: Bool {
        guard !boxes.isEmpty, !isInsideTable(head), !isInsideBlockQuote(head),
              let a = activeStack(at: head) else { return false }
        return a.box is BlockBox
    }

    private func inlineButtonSelection() -> (region: LeafTextRegion, start: Int, end: Int)? {
        guard selFrom != selTo, let (region, start) = leafRegion(containingGlobal: selFrom) else { return nil }
        if case .code = region.ref { return nil }
        let end = selTo - region.globalStart
        guard end <= region.layout.attributedString.length else { return nil }
        return (region, start, end)
    }

    var canMakeSelectionInlineButton: Bool {
        inlineButtonSelection() != nil && !selectedText().isEmpty
    }

    var canInsertInlineButton: Bool {
        if selFrom != selTo { return canMakeSelectionInlineButton }
        guard let region = leafRegion(containingGlobal: head)?.region else { return false }
        if case .code = region.ref { return false }
        return true
    }

    func insertInlineButton(with button: ButtonRef) {
        guard !boxes.isEmpty else { return }
        if selFrom != selTo {
            makeSelectionInlineButton(with: button)
            return
        }
        guard let (region, local) = leafRegion(containingGlobal: head) else { return }
        if case .code = region.ref { return }
        editing {
            replaceInlineAtom(in: region, from: local, to: local, attributes: buttonAttributes(button))
        }
    }

    func makeSelectionInlineButton(with button: ButtonRef) {
        guard let (region, start, end) = inlineButtonSelection() else { return }
        editing {
            replaceInlineAtom(in: region, from: start, to: end, attributes: buttonAttributes(button))
        }
    }

    func replaceInlineButton(at pos: Int, matching expected: ButtonRef? = nil, with button: ButtonRef?) {
        guard let (region, local) = leafRegion(containingGlobal: pos),
              local < region.layout.attributedString.length,
              let attachment = ButtonTextAttachment.attribute(region.layout.attributedString.attribute(.attachment, at: local, effectiveRange: nil))
        else { return }
        if let expected, attachment.button != expected { return }
        editing {
            replaceInlineAtom(in: region, from: local, to: local + 1, attributes: button.map(buttonAttributes))
        }
    }

    private func buttonAttributes(_ button: ButtonRef) -> [NSAttributedString.Key: Any] {
        var attributes = CharacterAttributes()
        attributes.button = button
        return mapper.attributes(for: attributes, style: .body)
    }

    func requestNewButton(forRow rowID: BlockID) {
        guard let buttonEditRequested else { return }
        buttonEditRequested(ButtonRef(label: [], action: .url("")), true) { [weak self] updated in
            guard let self, let updated, let row = self.buttonRowBox(withID: rowID) else { return }
            self.editing {
                row.appendButton(updated)
                self.recomputeSpans()
                let caret = row.nodeStart + row.buttons.count
                self.anchor = caret; self.head = caret
            }
        }
    }

    private func liveIndex(of clicked: ButtonRef, clickedAt index: Int, in row: ButtonRowBox) -> Int? {
        if row.buttons.indices.contains(index), row.buttons[index] == clicked { return index }
        return row.buttons.firstIndex(of: clicked)
    }

    func setButtonRowAlignment(rowID: BlockID, _ alignment: ButtonRowAlignment) {
        guard let row = buttonRowBox(withID: rowID) else { return }
        editing {
            row.setAlignment(alignment)
            recomputeSpans()
        }
    }

    func deleteButtonRow(rowID: BlockID) {
        guard let row = buttonRowBox(withID: rowID),
              let (stack, index) = owningStack(ofButtonRow: row) else { return }
        editing { removeButtonRow(row, from: stack, at: index) }
    }

    private func removeButtonRow(_ row: ButtonRowBox, from stack: BlockStack, at index: Int) {
        let start = row.nodeStart
        guard removeBox(in: stack, at: index) else { return }
        let caret = snapToRenderable(max(0, start), forward: false)
        anchor = caret; head = caret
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

    func inlineButton(atCanvasPoint point: CGPoint) -> (attachment: ButtonTextAttachment, position: Int)? {
        for region in allLeafRegions() {
            let attr = region.layout.attributedString
            var found: (ButtonTextAttachment, Int)?
            attr.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attr.length), options: []) { value, range, stop in
                guard let attachment = ButtonTextAttachment.attribute(value),
                      let box = region.layout.selectionRects(start: range.location, end: range.location + 1).first
                else { return }
                let canvasRect = box.offsetBy(dx: region.canvasOrigin.x, dy: region.canvasOrigin.y)
                if canvasRect.contains(point) {
                    found = (attachment, region.globalStart + range.location)
                    stop.pointee = true
                }
            }
            if let found { return found }
        }
        return nil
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
