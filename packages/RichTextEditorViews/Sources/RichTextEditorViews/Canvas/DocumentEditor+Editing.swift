import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func editing(coalescing: UndoCoalescing = .none, original: EditSnapshot? = nil, replacingSelection: Bool = false, _ body: () -> Void) {
        if !isUpdatingTextInput {
            unmark()
        }
        let continuesComposition = isUpdatingTextInput && hasMarkedText()
        let beforeAnchor = anchor, beforeHead = head
        let continuesRun = coalescing != .none && beforeAnchor == beforeHead
            && (openUndoRun.map { $0.kind == coalescing && $0.caret == beforeHead } ?? false)
        let before: EditSnapshot? = continuesRun || continuesComposition ? nil : (original ?? (currentModelBlocks(), beforeAnchor, beforeHead))
        if replacingSelection && hasSelection { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
        body()
        if let before {
            registerUndo(snapshot: before)
        }
        openUndoRun = (coalescing != .none && anchor == head) ? (coalescing, head) : nil
        recomputeDocumentHasSpoilers()
        scheduleSyntaxHighlightPass()
        invalidateIntrinsicContentSize(); needsLayout = true; needsDisplay = true
        postAccessibilityValueChanged()
        if !isUpdatingTextInput {
            notifySelectionChanged(caretMoved: anchor != beforeAnchor || head != beforeHead)
        }
    }

    func restore(_ snapshot: EditSnapshot) {
        setModelBlocks(snapshot.blocks, width: effectiveWidth)
        anchor = min(snapshot.anchor, documentSize)
        head = min(snapshot.head, documentSize)
    }

    private func registerUndo(snapshot: EditSnapshot) {
        effectiveUndoManager?.registerUndo(withTarget: self) { target in
            let redo = (target.currentModelBlocks(), target.anchor, target.head)
            target.restore(snapshot)
            target.registerUndo(snapshot: redo)
            target.notifySelectionChanged()
        }
    }

    func applyReplace(globalFrom: Int, globalTo: Int, text: String) {
        guard !boxes.isEmpty else { return }
        let lo = clampGlobal(min(globalFrom, globalTo))
        let hi = clampGlobal(max(globalFrom, globalTo))
        guard let start = activeStack(at: lo), let end = activeStack(at: hi), start.stack === end.stack else { return }
        let size = (text as NSString).length
        let startBox = start.box
        let endBox = end.box
        let insertionPosition = startBox.textStart + start.local
        if start.index != end.index, let first = startBox as? BlockBox, let last = endBox as? BlockBox {
            let prefix = first.currentParagraph().split(at: start.local, newID: BlockID.generate()).0
            let suffix = last.currentParagraph().split(at: end.local, newID: BlockID.generate()).1
            var merged = prefix
            if !text.isEmpty {
                let attributes = mapper.characterAttributes(from: typingAttributesAtGlobal(insertionPosition))
                merged.runs.append(TextRun(text: text, attributes: attributes))
            }
            let box = BlockBox(paragraph: merged.merging(suffix), mapper: first.mapper, width: effectiveWidth)
            start.stack.boxes.replaceSubrange(start.index...end.index, with: [box])
            recomputeSpans()
            placeCaret(box.textStart + prefix.utf16Count + size)
            return
        }
        let attributes = typingAttributesAtGlobal(insertionPosition)
        clearCodeLanguageIfCovered(startBox, lo: lo, hi: hi)
        if start.index == end.index {
            startBox.textLayout.replace(start: start.local, end: end.local, text: text, attributes: attributes)
            recomputeSpans(afterEditing: startBox)
        } else {
            clearCodeLanguageIfCovered(endBox, lo: lo, hi: hi)
            startBox.textLayout.replace(start: start.local, end: startBox.textLength, text: text, attributes: attributes)
            endBox.textLayout.replace(start: 0, end: end.local)
            if end.index > start.index + 1 {
                start.stack.boxes.removeSubrange((start.index + 1)..<end.index)
            }
            recomputeSpans()
        }
        placeCaret(startBox.textStart + start.local + size)
    }

    func clearCodeLanguageIfCovered(_ box: any CanvasBlock, lo: Int, hi: Int) {
        guard let code = box as? CodeBlockBox, lo <= code.nodeStart,
              hi >= code.textStart + code.textLength else { return }
        code.languageLayout.replace(start: 0, end: code.languageLength)
    }

    func deleteMediaBox(at index: Int) {
        guard removeBox(at: index) else { return }
        let previous = index > 0 ? boxes[index - 1] : nil
        placeCaret(previous.map { $0.textStart + $0.textLength } ?? boxes[0].textStart)
    }

    func removeBox(in stack: BlockStack? = nil, at index: Int) -> Bool {
        let stack = stack ?? root
        guard stack.boxes.indices.contains(index) else { return false }
        stack.boxes.remove(at: index)
        if stack.boxes.isEmpty { stack.boxes = [makeBodyParagraph()] }
        recomputeSpans()
        return true
    }

    func activeStack(at pos: Int) -> (stack: BlockStack, box: CanvasBlock, local: Int, index: Int)? {
        func descend(_ stack: BlockStack) -> (stack: BlockStack, box: CanvasBlock, local: Int, index: Int)? {
            guard let index = stack.lastNodeIndex(startingAtOrBefore: pos) else { return nil }
            let box = stack.boxes[index]
            if pos > box.nodeStart {
                if let quote = box as? BlockQuoteBox, pos < box.nodeStart + box.nodeSize { return descend(quote.children) }
                if let table = box as? TableBlockBox, pos < box.nodeStart + box.nodeSize { return table.cellStack(containing: pos) }
            }
            return box.textOffset(at: pos).map { (stack, box, $0, index) }
        }
        if let active = descend(root) { return active }
        guard !isInsideBlockQuote(pos), !isInsideTable(pos), let resolved = resolveBox(at: pos),
              !(resolved.box is TableBlockBox), !(resolved.box is BlockQuoteBox), !(resolved.box is ButtonRowBox) else { return nil }
        if let (region, _) = leafRegion(containingGlobal: pos), region.globalStart != resolved.box.textStart,
           resolved.box.leafRegions().contains(where: { $0.globalStart == region.globalStart }) {
            return nil
        }
        return (root, resolved.box, resolved.local, resolved.index)
    }

    func stackContainingCodeBox(id: BlockID) -> (stack: BlockStack, box: CodeBlockBox, index: Int)? {
        root.firstResultInTree { stack, index, box in
            guard let code = box as? CodeBlockBox, code.id == id else { return nil }
            return (stack, code, index)
        }
    }

    func selectionEndpointsEditableTopLevel(_ a: Int, _ b: Int) -> Bool {
        if isInsideTable(a) || isInsideBlockQuote(a) || isInsideTable(b) || isInsideBlockQuote(b) { return false }
        if let ra = resolveBox(at: a), ra.box is TableBlockBox || ra.box is BlockQuoteBox || ra.box is ButtonRowBox { return false }
        if let rb = resolveBox(at: b), rb.box is TableBlockBox || rb.box is BlockQuoteBox || rb.box is ButtonRowBox { return false }
        return true
    }

    func sameOwningStack(_ a: Int, _ b: Int) -> Bool {
        guard let sa = owningStack(at: a), let sb = owningStack(at: b) else { return false }
        return sa === sb
    }

    func owningStack(at pos: Int) -> BlockStack? {
        if let active = activeStack(at: pos) { return active.stack }
        return root.firstResultInTree { stack, _, box in
            guard !(box is BlockQuoteBox), !(box is TableBlockBox) else { return nil }
            return box.textOffset(at: pos, includingSecondary: true) == nil ? nil : stack
        }
    }

    func isInsideBlockQuote(_ pos: Int) -> Bool { isInsideContainer(BlockQuoteBox.self, at: pos) }
    func isInsideTable(_ pos: Int) -> Bool { isInsideContainer(TableBlockBox.self, at: pos) }

    private func isInsideContainer<T: CanvasBlock>(_ type: T.Type, at pos: Int) -> Bool {
        guard let index = root.lastNodeIndex(startingAtOrBefore: pos), let box = boxes[index] as? T else { return false }
        return box.textOffset(at: pos, includingSecondary: true) != nil
    }

    func applySelectionReplace(globalFrom: Int, globalTo: Int, text: String) {
        let lower = min(globalFrom, globalTo)
        let covered = Set(mediaBoxesFullyCovered(from: lower, to: max(globalFrom, globalTo)).map(\.id))
        applyRangeReplace(globalFrom: globalFrom, globalTo: globalTo, text: covered.isEmpty ? text : "")
        guard !covered.isEmpty else { return }
        boxes = boxes.filter { !covered.contains($0.id) }
        if boxes.isEmpty { boxes = [makeBodyParagraph()] }
        recomputeSpans()
        let caret = clampGlobal(lower)
        placeCaret(caret)
        let spot = snapToRenderable(caret, forward: true)
        if !text.isEmpty { applyRangeReplace(globalFrom: spot, globalTo: spot, text: text) }
    }

    private func applyRangeReplace(globalFrom: Int, globalTo: Int, text: String) {
        if let from = leafRegion(containingGlobal: clampGlobal(min(globalFrom, globalTo)))?.region,
           let to = leafRegion(containingGlobal: clampGlobal(max(globalFrom, globalTo)))?.region,
           regionIsOffTheTopLevelEngine(from) || regionIsOffTheTopLevelEngine(to) {
            if from.globalStart == to.globalStart {
                return applyLeafReplace(globalFrom: globalFrom, globalTo: globalTo, text: text)
            }
        } else if selectionEndpointsEditableTopLevel(globalFrom, globalTo) || sameOwningStack(globalFrom, globalTo) {
            return applyReplace(globalFrom: globalFrom, globalTo: globalTo, text: text)
        }
        applyMultiRegionClear(globalFrom: globalFrom, globalTo: globalTo, text: text)
    }

    func regionIsOffTheTopLevelEngine(_ region: LeafTextRegion) -> Bool {
        switch region.ref {
        case .quoteAuthor, .codeLanguage:
            return true
        case .paragraph, .caption, .code, .pullQuote, .detailsTitle:
            return false
        }
    }

    func caretSnappedIntoContainer(_ pos: Int) -> Int {
        guard let r = resolveBox(at: pos) else { return pos }
        if !isInsideTable(pos), let table = r.box as? TableBlockBox {
            let snap = pos <= table.nodeStart
                ? table.cellTextStart(row: 0, column: 0)
                : table.cellTextStart(row: table.rowCount - 1, column: table.columnCount - 1)
            return snap ?? pos
        }
        if !isInsideBlockQuote(pos), let bq = r.box as? BlockQuoteBox,
           let first = bq.children.boxes.first?.leafRegions().first {
            return first.globalStart
        }
        return pos
    }

    func insertParagraphBreak(newParagraphAsBody: Bool = false) {
        guard !boxes.isEmpty else { return }
        if selFrom == selTo, let row = buttonRow(containing: head), let i = boxIndex(of: row) {
            editing { insertBodyParagraph(at: i + 1) }
            return
        }
        editing(replacingSelection: true) {
            guard let active = activeStack(at: head), let p = active.box as? BlockBox else { return }
            let (upper, lower) = p.currentParagraph().split(at: active.local, newID: BlockID.generate())
            let lowerParagraph = newParagraphAsBody
                ? ParagraphBlock(id: lower.id, style: .body, paragraph: .default, list: nil, runs: lower.runs)
                : lower
            let upperBox = BlockBox(paragraph: upper, mapper: p.mapper, width: effectiveWidth)
            let lowerBox = BlockBox(paragraph: lowerParagraph, mapper: p.mapper, width: effectiveWidth)
            active.stack.boxes.replaceSubrange(active.index...active.index, with: [upperBox, lowerBox])
            recomputeSpans()
            placeCaret(lowerBox.textStart)
        }
    }

    func mergeParagraphs(in stack: BlockStack, upperIndex: Int) {
        guard stack.boxes.indices.contains(upperIndex), stack.boxes.indices.contains(upperIndex + 1),
              let upper = stack.boxes[upperIndex] as? BlockBox,
              let lower = stack.boxes[upperIndex + 1] as? BlockBox else { return }
        let joinLocal = upper.currentParagraph().utf16Count
        let merged = upper.currentParagraph().merging(lower.currentParagraph())
        let mergedBox = BlockBox(paragraph: merged, mapper: upper.mapper, width: effectiveWidth)
        stack.boxes.replaceSubrange(upperIndex...(upperIndex + 1), with: [mergedBox])
        recomputeSpans()
        placeCaret(mergedBox.textStart + joinLocal)
    }

    func insertCaptionedMedia(_ makeBox: () -> CaptionedMediaBlock) {
        guard !boxes.isEmpty else { return }
        editing(replacingSelection: true) {
            guard let position = resolveBox(at: head) else { return }
            let media = makeBox()
            insertBox(media, in: root, at: position.index, offset: position.local)
            placeCaret(media.textStart)
        }
    }

    func insertBox(_ box: CanvasBlock, in stack: BlockStack, at index: Int, offset: Int, replacingEmptyParagraph: Bool = false) {
        if let paragraph = stack.boxes[index] as? BlockBox, offset > 0, offset < paragraph.textLength {
            let (upper, lower) = paragraph.currentParagraph().split(at: offset, newID: BlockID.generate())
            stack.boxes.replaceSubrange(index...index, with: [
                BlockBox(paragraph: upper, mapper: mapper, width: effectiveWidth),
                box,
                BlockBox(paragraph: lower, mapper: mapper, width: effectiveWidth),
            ])
        } else if replacingEmptyParagraph, stack.boxes[index].textLength == 0 {
            stack.boxes[index] = box
        } else {
            stack.boxes.insert(box, at: offset == 0 ? index : index + 1)
        }
        recomputeSpans()
    }

    func makeBodyParagraph(text: String = "") -> BlockBox {
        let runs = text.isEmpty ? [] : [TextRun(text: text)]
        return BlockBox(paragraph: ParagraphBlock(id: BlockID.generate(), runs: runs),
                        mapper: mapper, width: effectiveWidth)
    }

    func insertBodyParagraph(in stack: BlockStack? = nil, at index: Int, text: String = "") {
        let stack = stack ?? root
        guard (0...stack.boxes.count).contains(index) else { return }
        let paragraph = makeBodyParagraph(text: text)
        stack.boxes.insert(paragraph, at: index)
        recomputeSpans()
        placeCaret(paragraph.textStart + (text as NSString).length)
    }

    func insertInlineAtom(replacing start: Int? = nil, deleting: Bool = false,
                          attributes: ([NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any]) {
        guard !boxes.isEmpty, !caretIsInCodeRegion() else { return }
        editing {
            if let start { (anchor, head) = (start, start + 1) }
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            guard !deleting, let (region, local) = prepareInlineInsertion(), !Self.regionIsCode(region.ref) else { return }
            let typing = typingAttributeDict(region: region, atLocal: local)
            replaceInlineAtom(in: region, from: local, to: local, attributes: attributes(typing))
        }
    }

    private var paragraphInsertionIndex: Int? {
        if let index = imageBox(atGap: head)?.index { return index }
        guard let row = buttonRow(containing: head), let index = boxIndex(of: row) else { return nil }
        return index + 1
    }

    private func prepareInlineInsertion() -> (region: LeafTextRegion, local: Int)? {
        if let location = leafRegion(containingGlobal: head) {
            return location
        }
        if let index = paragraphInsertionIndex {
            insertBodyParagraph(at: index)
        } else {
            placeCaret(snapToRenderable(head, forward: true))
        }
        return leafRegion(containingGlobal: head)
    }

    func replaceInlineAtom(in region: LeafTextRegion, from: Int, to: Int, attributes: [NSAttributedString.Key: Any]?) {
        region.layout.replace(start: from, end: to, text: attributes == nil ? "" : "\u{FFFC}", attributes: attributes ?? [:])
        recomputeSpans()
        placeCaret(region.globalStart + from + (attributes == nil ? 0 : 1))
    }

    private func exitQuoteFromBlankLine() -> Bool {
        guard selFrom == selTo, !isInsideTable(head), let pos = resolveBox(at: head),
              pos.local == pos.box.textLength, pos.box is CodeBlockBox || pos.box is PullQuoteBox else { return false }
        let text = pos.box.textLayout.attributedString.string as NSString
        if text.length == 0, pos.box is CodeBlockBox {
            makeCodeBlock()
        } else if text.length == 0, let quote = pos.box as? PullQuoteBox, quote.authorLength == 0 {
            makePullQuote()
        } else {
            guard text.length == 0 || text.hasSuffix("\n") else { return false }
            editing {
                if text.length > 0 { pos.box.textLayout.replace(start: text.length - 1, end: text.length) }
                insertBodyParagraph(at: pos.index + 1)
            }
        }
        return true
    }

    private func insertionText(_ text: String, for region: LeafTextRegion) -> String {
        guard case .codeLanguage = region.ref, text.rangeOfCharacter(from: .newlines) != nil else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            result.unicodeScalars.append(CharacterSet.newlines.contains(scalar) ? " " : scalar)
        }
        return result
    }

    func applyLeafReplace(globalFrom: Int, globalTo: Int, text: String) {
        guard let (region, _) = leafRegion(containingGlobal: clampGlobal(min(globalFrom, globalTo))) else { return }
        let lo = clampGlobal(min(globalFrom, globalTo)) - region.globalStart
        let hi = min(clampGlobal(max(globalFrom, globalTo)) - region.globalStart, region.length)
        guard lo >= 0, hi >= lo else { return }
        let text = insertionText(text, for: region)
        let attrs = typingAttributeDict(region: region, atLocal: lo)
        region.layout.replace(start: lo, end: hi, text: text, attributes: attrs)
        recomputeSpans()
        placeCaret(region.globalStart + lo + (text as NSString).length)
    }

    func applyMultiRegionClear(globalFrom: Int, globalTo: Int, text: String) {
        let lo = clampGlobal(min(globalFrom, globalTo))
        let hi = clampGlobal(max(globalFrom, globalTo))
        guard lo < hi else { return }
        var touched: [(region: LeafTextRegion, rLo: Int, rHi: Int)] = []
        forEachTextRange(from: lo, to: hi) { touched.append(($0, $1.lowerBound, $1.upperBound)) }
        let anchorRegion = leafRegion(containingGlobal: lo) ?? touched.first.map { (region: $0.region, local: $0.rLo) }
        let text = anchorRegion.map { insertionText(text, for: $0.region) } ?? text
        let insertAttrs = anchorRegion.map { typingAttributeDict(region: $0.region, atLocal: $0.local) } ?? [:]
        for t in touched {
            let isAnchor = (anchorRegion?.region.layout) === t.region.layout
            t.region.layout.replace(start: t.rLo, end: t.rHi, text: isAnchor ? text : "", attributes: isAnchor ? insertAttrs : [:])
        }
        if !text.isEmpty, let a = anchorRegion, !touched.contains(where: { $0.region.layout === a.region.layout }) {
            a.region.layout.replace(start: a.local, end: a.local, text: text, attributes: insertAttrs)
        }
        recomputeSpans()
        placeCaret(anchorRegion.map { $0.region.globalStart + $0.local + (text as NSString).length } ?? clampGlobal(lo))
    }

    public func commitText(_ text: String) { commitText(text, original: nil) }

    func commitText(_ text: String, original: EditSnapshot?) {
        clearTableSelection()
        selectedCollageTile = nil
        let kind: UndoCoalescing = text == "\n" ? .none : .typing
        let inLeaf: Bool
        if selFrom != selTo {
            guard let (region, _) = leafRegion(containingGlobal: selFrom), regionIsOffTheTopLevelEngine(region),
                  selTo <= region.globalStart + region.length else {
                return editing(coalescing: kind, original: original) {
                    applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: text)
                }
            }
            inLeaf = true
        } else if let index = root.lastNodeIndex(startingAtOrBefore: head),
                  let paragraph = boxes[index] as? BlockBox, head <= paragraph.textStart + paragraph.textLength {
            inLeaf = false
        } else if let index = paragraphInsertionIndex {
            return editing(original: original) { insertBodyParagraph(at: index, text: text) }
        } else {
            if !isInsideTable(head), !isInsideBlockQuote(head) { placeCaret(caretSnappedIntoContainer(head)) }
            inLeaf = leafRegion(containingGlobal: head).map { regionIsOffTheTopLevelEngine($0.region) } == true || isInsideTable(head)
        }
        editing(coalescing: kind, original: original) {
            replaceText(from: selFrom, to: selTo, inLeaf: inLeaf, with: text)
            pendingFormatToggles.removeAll()
        }
    }

    func performDeleteBackward() {
        guard !boxes.isEmpty else { return }
        if let tile = selectedCollageTile {
            removeCollageTile(group: tile.group, index: tile.index)
            return
        }
        if let tableSelection { return deleteTableSelection(columns: tableSelection.kind.isColumn) }
        if let index = selectedMediaIndex { return editing { deleteMediaBox(at: index) } }
        if deleteButtonPillIfNeeded() { return }
        guard !hasSelection else {
            editing(coalescing: .deleting) { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }
            return
        }
        let caret = leafRegion(containingGlobal: head)
        if let (region, local) = caret {
            if local > 0, case let range = region.characterRange(at: head - 1), range.length > 1 {
                return deleteBackwardText(inLeaf: true, range: range)
            }
            if case .codeLanguage(let id) = region.ref {
                if local > 0 { return deleteBackwardText(inLeaf: true) }
                if let owner = stackContainingCodeBox(id: id) {
                    if region.length == 0, owner.box.textLength == 0 {
                        editing {
                            let paragraph = ParagraphBlock(id: owner.box.id)
                            let body = BlockBox(paragraph: paragraph, mapper: mapper, width: effectiveWidth)
                            owner.stack.boxes[owner.index] = body
                            recomputeSpans()
                            placeCaret(body.textStart)
                        }
                    } else {
                        stepBefore(region.globalStart)
                    }
                    return
                }
            }
        }

        let inTable = isInsideTable(head)
        if inTable || isInsideBlockQuote(head) {
            guard let active = activeStack(at: head) else { return }
            if active.local > 0 {
                deleteBackwardText(inLeaf: inTable)
            } else if active.index > 0 {
                editing { mergeParagraphs(in: active.stack, upperIndex: active.index - 1) }
            } else if inTable {
                if let table = activeTable(), table.row == 0, table.col == 0,
                   table.box.isTextuallyEmpty {
                    editing { deleteTableBlock(at: table.index) }
                } else {
                    stepBefore(head)
                }
            } else if active.stack.boxes.count == 1, active.box is BlockBox {
                unwrapBlockQuoteLevel()
            } else {
                stepBefore(head)
            }
            return
        }
        if let index = imageBox(atGap: head)?.index {
            editing { deleteMediaBox(at: index) }
            return
        }
        if let (region, local) = caret, case .quoteAuthor = region.ref {
            if local > 0 { deleteBackwardText(inLeaf: true) }
            return
        }
        guard let position = resolveBox(at: head) else { return }
        if position.local > 0 {
            deleteBackwardText(inLeaf: false)
            return
        }
        if position.box is CaptionedMediaBlock {
            editing { deleteMediaBox(at: position.index) }
            return
        }
        let isEmptyParagraph = position.box is BlockBox && position.box.textLength == 0
        if position.box.textLength == 0 {
            if position.box is CodeBlockBox { makeCodeBlock(); return }
            if position.box is PullQuoteBox { makePullQuote(); return }
            if let list = (position.box as? BlockBox)?.listMembership {
                if list.level > 0 { outdent() } else { setList(nil) }
                return
            }
        }
        guard position.index > 0 else {
            if isEmptyParagraph, boxes.count > 1 {
                editing {
                    _ = removeBox(at: 0)
                    placeCaret(firstRenderableGlobal())
                }
            }
            return
        }
        let preceding = boxes[position.index - 1]
        if preceding is CaptionedMediaBlock, isEmptyParagraph {
            let previous = prevTextPosition(before: head)
            editing {
                _ = removeBox(at: position.index)
                placeCaret(previous)
            }
        } else if preceding is CaptionedMediaBlock || preceding is TableBlockBox || preceding is ButtonRowBox {
            stepBefore(head)
        } else {
            let start = preceding.textStart + preceding.textLength
            editing { applyReplace(globalFrom: start, globalTo: head, text: "") }
        }
    }

    private func deleteBackwardText(inLeaf: Bool, range: NSRange? = nil) {
        editing(coalescing: .deleting) {
            replaceText(from: range?.location ?? (head - 1), to: range.map(NSMaxRange) ?? head, inLeaf: inLeaf, with: "")
        }
    }

    private func replaceText(from: Int, to: Int, inLeaf: Bool, with text: String) {
        if inLeaf {
            applyLeafReplace(globalFrom: from, globalTo: to, text: text)
        } else {
            applyReplace(globalFrom: from, globalTo: to, text: text)
        }
    }

    private func stepBefore(_ position: Int) {
        let previous = prevTextPosition(before: position)
        if previous != head { setCaret(global: previous) }
    }

    func moveCaretFromCodeLanguageToBody() -> Bool {
        guard selFrom == selTo, let (region, _) = leafRegion(containingGlobal: head),
              case .codeLanguage(let id) = region.ref,
              let owner = stackContainingCodeBox(id: id) else { return false }
        setCaret(global: owner.box.textStart)
        return true
    }

    func insertReturn(leavingBlock: Bool) {
        if leavingBlock { return leaveBlockWithReturn() }
        if moveCaretFromCodeLanguageToBody() { return }
        if let active = activeStack(at: head), let item = active.box as? BlockBox, let list = item.listMembership {
            if item.textLength > 0 { insertParagraphBreak() } else if list.level > 0 { outdent() } else { setList(nil) }
        } else if !exitQuoteFromBlankLine(), !exitBlockQuoteFromBlankLine() {
            commitText("\n")
        }
    }

    private func leaveBlockWithReturn() {
        clearTableSelection()
        if isInsideTable(head), let table = activeTable() {
            if let exit = positionAfterTable(at: table.index) { setCaret(global: exit) } else { editing { insertBodyParagraph(at: boxes.count) } }
        } else if selFrom == selTo, let index = imageBox(atGap: head)?.index {
            editing { insertBodyParagraph(at: index) }
        } else if selFrom == selTo, let position = resolveBox(at: head),
                  position.box is CaptionedMediaBlock || position.box is CodeBlockBox || position.box is PullQuoteBox || position.box is ButtonRowBox {
            editing { insertBodyParagraph(at: position.index + 1) }
        } else {
            insertParagraphBreak(newParagraphAsBody: true)
        }
    }

    private func exitBlockQuoteFromBlankLine() -> Bool {
        guard selFrom == selTo, isInsideBlockQuote(head), let active = activeStack(at: head), let child = active.box as? BlockBox,
               active.local == child.textLength, let (quote, parent, index, _) = enclosingBlockQuote(at: head), quote.children.boxes.last === child else { return false }
        let isEmpty = child.textLength == 0, dropsQuote = isEmpty && quote.children.boxes.count == 1
        guard isEmpty || child.textLayout.attributedString.string.hasSuffix("\n") else { return false }
        editing {
            if dropsQuote { parent.boxes.remove(at: index) } else if isEmpty { quote.children.boxes.removeLast() } else {
                child.textLayout.replace(start: child.textLength - 1, end: child.textLength)
            }
            insertBodyParagraph(in: parent, at: dropsQuote ? index : index + 1)
        }
        return true
    }

    func insertNewline(_: Any?) {
        if let onReturnKey = onReturnKey, onReturnKey() { return }
        clearTableSelection()
        if moveCaretFromCodeLanguageToBody() { return }
        if selFrom == selTo, let i = imageBox(atGap: head)?.index {
            editing { insertBodyParagraph(at: i) }
            return
        }
        if let (region, _) = leafRegion(containingGlobal: selFrom), case .pullQuote = region.ref,
           selTo <= region.globalStart + region.length {
            if !exitQuoteFromBlankLine() { commitText("\n") }
            return
        }
        if selFrom == selTo, let active = activeStack(at: head), let p = active.box as? BlockBox,
           p.style.editorHeadingSize != nil, p.listMembership == nil,
           active.local >= p.currentParagraph().utf16Count {
            insertParagraphBreak(newParagraphAsBody: true)
            return
        }
        insertParagraphBreak()
    }

    func deleteBackward(_: Any?) { performDeleteBackward() }

    func deleteForward(_: Any?) {
        if let tableSelection { return deleteTableSelection(columns: tableSelection.kind.isColumn) }
        if let index = selectedMediaIndex, boxes[index] is MediaBlockBox { return editing { deleteMediaBox(at: index) } }
        performDeleteForward()
    }

    func performDeleteForward() {
        guard !boxes.isEmpty else { return }
        if hasSelection {
            performDeleteBackward()
            return
        }
        guard let (region, local) = leafRegion(containingGlobal: head) else { return }
        switch region.ref {
        case .paragraph, .code: break
        default: return
        }
        let text = region.layout.attributedString.string as NSString
        if local < text.length {
            return deleteBackwardText(inLeaf: isInsideTable(head), range: NSRange(location: head, length: text.rangeOfComposedCharacterSequence(at: local).length))
        }
        if isInsideTable(head) || isInsideBlockQuote(head) {
            guard let active = activeStack(at: head), active.box is BlockBox,
                  active.stack.boxes.indices.contains(active.index + 1),
                  active.stack.boxes[active.index + 1] is BlockBox else { return }
            editing { mergeParagraphs(in: active.stack, upperIndex: active.index) }
            return
        }
        guard let pos = resolveBox(at: head), pos.box is BlockBox, boxes.indices.contains(pos.index + 1),
              boxes[pos.index + 1] is BlockBox else { return }
        let next = boxes[pos.index + 1]
        editing { applyReplace(globalFrom: head, globalTo: next.textStart, text: "") }
    }

    func delete(to target: Int, forward: Bool) {
        guard selFrom == selTo, tableSelection == nil, let (region, local) = leafRegion(containingGlobal: head) else {
            return forward ? deleteForward(nil) : deleteBackward(nil)
        }
        let line = region.line(at: local), edge = min(max(target, region.globalStart + line.start), region.globalStart + line.end)
        guard edge != head else { return forward ? deleteForward(nil) : deleteBackward(nil) }
        deleteBackwardText(inLeaf: true, range: NSRange(location: min(head, edge), length: abs(edge - head)))
    }

    func insertTab(_: Any?) { moveToCell(forward: true) }
    func insertBacktab(_: Any?) { moveToCell(forward: false) }
}
