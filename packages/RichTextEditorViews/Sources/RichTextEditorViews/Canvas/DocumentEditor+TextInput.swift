import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {
    func text(inGlobalRange lo0: Int, _ hi0: Int) -> String {
        let lo = clampGlobal(min(lo0, hi0)), hi = clampGlobal(max(lo0, hi0))
        var result = ""
        forEachTextRange(from: lo, to: hi) { region, range in
            result += region.text(in: range)
        }
        return result
    }

    func replace(globalRange r: (Int, Int), withText text: String) {
        editing { applySelectionReplace(globalFrom: r.0, globalTo: r.1, text: text) }
    }

    func typingAttributeDict(region: LeafTextRegion, atLocal location: Int) -> [NSAttributedString.Key: Any] {
        if case .code = region.ref {
            return CodeBlockBox.codeAttributes(appearance: mapper.appearance)
        }
        if case .codeLanguage = region.ref {
            return CodeBlockBox.languageAttributes(appearance: mapper.appearance)
        }
        if isUpdatingTextInput, let state = markedTextState {
            return state.attributes
        }
        let storage = region.layout.attributedString
        if storage.length == 0 {
            if case .pullQuote = region.ref {
                let quoteMapper = (activeStack(at: region.globalStart)?.box as? PullQuoteBox)?.mapper ?? mapper
                return applyPendingFormat(to: PullQuoteBox.pullQuoteTypingAttributes(quoteMapper))
            }
            if case .quoteAuthor(let id) = region.ref, let quote = boxes.first(where: { ($0 as? PullQuoteBox)?.id == id }) as? PullQuoteBox {
                return applyPendingFormat(to: quote.authorTypingAttributes())
            }
            let caption = if case .caption = region.ref { true } else { false }
            let owner = caption ? nil : activeStack(at: region.globalStart)?.box as? BlockBox
            let textMapper = owner?.mapper ?? mapper
            let style: ParagraphStyleName = caption ? .caption : owner?.style ?? .body
            var attrs = textMapper.attributes(for: CharacterAttributes(), style: style)
            attrs[.paragraphStyle] = textMapper.styleSheet.paragraphStyle(
                for: style, attributes: owner?.displayParagraphAttributes ?? .default, list: owner?.listMembership).attribute
            return applyPendingFormat(to: attrs)
        }
        var attrs = storage.attributes(at: min(max(0, location - 1), storage.length - 1), effectiveRange: nil)
        attrs.removeValue(forKey: .attachment)
        attrs.removeValue(forKey: .rtFormula)
        if attrs[.link] != nil {
            let left = location >= 1 ? linkString(storage.attribute(.link, at: location - 1, effectiveRange: nil)) : nil
            let right = location < storage.length ? linkString(storage.attribute(.link, at: location, effectiveRange: nil)) : nil
            if left == nil || left != right {
                attrs.removeValue(forKey: .link)
                attrs[.foregroundColor] = editorAppearance.unlinkedForeground(for: region.ref).ink
            }
        }
        return applyPendingFormat(to: attrs)
    }

    func typingAttributesAtGlobal(_ pos: Int) -> [NSAttributedString.Key: Any] {
        if let (region, local) = leafRegion(containingGlobal: clampGlobal(pos)) {
            return typingAttributeDict(region: region, atLocal: local)
        }
        return applyPendingFormat(to: mapper.attributes(for: CharacterAttributes(), style: .body))
    }

    public var selectedGlobalRange: (Int, Int) {
        get { (anchor, head) }
        set { setSelection(from: clampGlobal(newValue.0), to: clampGlobal(newValue.1)) }
    }

    func firstRenderableGlobal() -> Int { snapToRenderable(0, forward: true) }
    func lastRenderableGlobal() -> Int { snapToRenderable(documentSize, forward: false) }

    func caretRect(forGlobal pos0: Int) -> CGRect {
        if tableSelection != nil { return .zero }
        let pos = clampGlobal(pos0)
        if let (r, local) = leafRegion(containingGlobal: pos) {
            var rect = r.layout.caretRect(atOffset: local).offsetBy(dx: r.canvasOrigin.x, dy: r.canvasOrigin.y)
            if r.layout.length == 0 {
                if case .quoteAuthor = r.ref {
                    rect.origin.x = r.canvasOrigin.x + r.layout.flow.width / 2
                } else {
                    switch activeStack(at: r.globalStart)?.box {
                    case let paragraph as BlockBox:
                        rect.origin.x = r.canvasOrigin.x + paragraph.emptyLineCaretOffset(width: r.layout.flow.width)
                    case let quote as PullQuoteBox: rect.origin.x = quote.frame.midX
                    default: break
                    }
                }
            }
            return rect
        }
        if let (row, index) = buttonRowPill(at: pos) {
            if let pill = row.pillCanvasRect(min(index, max(0, row.buttons.count - 1))) {
                return CGRect(x: pill.maxX + 1, y: pill.minY, width: 2, height: pill.height)
            }
            return CGRect(x: row.frame.minX, y: row.frame.minY, width: 2, height: row.height)
        }
        if let box = imageBox(atGap: pos)?.box {
            return CGRect(x: box.frame.minX, y: box.mediaOrigin.y, width: 2, height: box.mediaAreaHeight)
        }
        return .zero
    }

    public func insert(_ text: String, replacing replacementRange: NSRange) {
        let range = textInputReplacementRange(replacementRange)
        guard !text.isEmpty || range.length > 0 else {
            unmark()
            return
        }
        isUpdatingTextInput = true
        defer { isUpdatingTextInput = false }
        var original: EditSnapshot?
        if replacementRange.location != NSNotFound || hasMarkedText() {
            if !hasMarkedText(), anchor != range.location || head != NSMaxRange(range) {
                breakUndoCoalescing()
                original = (currentModelBlocks(), anchor, head)
            }
            anchor = range.location
            head = NSMaxRange(range)
        }
        commitText(text, original: original)
        markedTextState = nil
        needsDisplay = true
        notifySelectionChanged()
    }

    public func mark(_ text: String, selecting selectedRange: NSRange, replacing replacementRange: NSRange) {
        if text.isEmpty, hasMarkedText() || replacementRange.location == NSNotFound {
            cancelMarkedText()
            return
        }
        let range = textInputReplacementRange(replacementRange)
        let attributes = markedTextState?.attributes ?? typingAttributesAtGlobal(range.location)
        let original = markedTextState?.original ?? (blocks: currentModelBlocks(), anchor: anchor, head: head)
        isUpdatingTextInput = true
        defer { isUpdatingTextInput = false }
        anchor = range.location
        head = NSMaxRange(range)
        if !text.isEmpty || range.length > 0 {
            commitText(text, original: original)
        }
        let length = min((text as NSString).length, head)
        if length > 0 {
            let marked = NSRange(location: head - length, length: length)
            markedTextState = (marked, attributes, original)
            let location = selectedRange.location == NSNotFound ? length : min(max(0, selectedRange.location), length)
            anchor = marked.location + location
            head = anchor + min(max(0, selectedRange.length), length - location)
        } else {
            markedTextState = nil
        }
        needsDisplay = true
        notifySelectionChanged()
    }

    public func unmark() {
        guard markedTextState != nil else { return }
        markedTextState = nil
        discardMarkedText()
        needsDisplay = true
    }

    func cancelMarkedText() {
        guard let original = markedTextState?.original else { return }
        markedTextState = nil
        restore(original)
        discardMarkedText()
        postAccessibilityValueChanged()
        notifySelectionChanged()
    }

    func hasMarkedText() -> Bool { markedTextState != nil }
    public var markedRange: NSRange { markedTextState?.range ?? NSRange(location: NSNotFound, length: 0) }
    public var selection: NSRange { NSRange(location: selFrom, length: selTo - selFrom) }

    private func textInputReplacementRange(_ range: NSRange) -> NSRange {
        clampedTextInputRange(range.location == NSNotFound ? markedTextState?.range ?? selection : range)
    }

    public func substring(in proposedRange: NSRange) -> (text: NSAttributedString, range: NSRange)? {
        let range = clampedTextInputRange(proposedRange)
        return (NSAttributedString(string: text(inGlobalRange: range.location, NSMaxRange(range))), range)
    }

    public func rect(for proposedRange: NSRange) -> (rect: NSRect, range: NSRange)? {
        let range = clampedTextInputRange(proposedRange)
        let rect = selectionRects(globalFrom: range.location, globalTo: NSMaxRange(range)).first ?? caretRect(forGlobal: range.location)
        return (rect, range)
    }

    private func clampedTextInputRange(_ proposedRange: NSRange) -> NSRange {
        let start = clampGlobal(proposedRange.location)
        let length = min(max(0, proposedRange.length), documentSize - start)
        return NSRange(location: start, length: length)
    }

    public func index(at point: NSPoint) -> Int { closestGlobalPosition(to: point) }
}
