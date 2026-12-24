import Foundation
import RichTextEditorCore

@available(macOS 12, *)
public enum ParagraphListSelection: Equatable {
    case none
    case marker(ListMarker)
    case mixed
}

@available(macOS 12, *)
public struct ParagraphFormatState: Equatable {
    public var style: ParagraphStyleName?
    public var list: ParagraphListSelection
    public var alignment: TextAlignment?
    public var blockQuoteDepth: Int
    public var isPullQuote: Bool
    public init(style: ParagraphStyleName? = nil, list: ParagraphListSelection = .none, alignment: TextAlignment? = nil, blockQuoteDepth: Int = 0, isPullQuote: Bool = false) {
        self.style = style
        self.list = list
        self.alignment = alignment
        self.blockQuoteDepth = blockQuoteDepth
        self.isPullQuote = isPullQuote
    }
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func selectionTouchesRange(lo: Int, hi: Int) -> Bool {
        guard selFrom <= hi else { return false }
        return selFrom == selTo ? selFrom >= lo : selTo > lo
    }

    private func forEachSelectedParagraph(_ visit: (BlockBox) -> Void) {
        let first = root.lastNodeIndex(startingAtOrBefore: selFrom) ?? 0
        for index in first..<boxes.count {
            let box = boxes[index]
            if box.nodeStart > selTo { break }
            if let paragraph = box as? BlockBox,
               selectionTouchesRange(lo: paragraph.textStart, hi: paragraph.textStart + paragraph.textLength) {
                visit(paragraph)
            }
        }
    }

    func currentParagraphFormatState() -> ParagraphFormatState {
        var state = ParagraphFormatState()
        var first = true
        forEachSelectedParagraph { paragraph in
            let list = paragraph.listMembership.map { ParagraphListSelection.marker($0.marker) } ?? .none
            if first {
                state.style = paragraph.style
                state.list = list
                state.alignment = paragraph.paragraphAttributes.alignment
                first = false
            } else {
                if state.style != paragraph.style { state.style = nil }
                if state.list != list { state.list = .mixed }
                if state.alignment != paragraph.paragraphAttributes.alignment { state.alignment = nil }
            }
        }
        state.blockQuoteDepth = blockQuoteDepth(at: head)
        state.isPullQuote = resolveBox(at: selFrom)?.box is PullQuoteBox
        return state
    }

    func setParagraphStyle(_ name: ParagraphStyleName) {
        guard !boxes.isEmpty else { return }
        editing {
            forEachSelectedParagraph { p in
                p.style = name
                var para = p.currentParagraph()
                para.runs = para.runs.map { run in
                    var a = run.attributes
                    a.fontSize = nil
                    a.fontFamily = nil
                    return RichTextEditorCore.TextRun(text: run.text, attributes: a)
                }
                p.layout.attributedString = mapper.attributedString(for: para)
            }
            recomputeSpans()
        }
    }

    private func selectedBoxRange(in boxes: [CanvasBlock]) -> ClosedRange<Int>? {
        var first: Int?
        var last: Int?
        for (index, box) in boxes.enumerated() where selectionTouchesRange(lo: box.textStart, hi: box.textStart + box.textLength) {
            first = first ?? index
            last = index
        }
        guard let first, let last else { return nil }
        return first...last
    }

    private func replaceTopLevelBoxes(_ range: ClosedRange<Int>, with replacement: [CanvasBlock], caretAtEnd: Bool = false) {
        boxes.replaceSubrange(range, with: replacement)
        recomputeSpans()
        let box = boxes[range.lowerBound]
        let caret = box.textStart + (caretAtEnd ? box.textLength : 0)
        anchor = caret; head = caret
    }

    func makeCodeBlock() {
        guard let range = selectedBoxRange(in: boxes) else { return }
        let single = range.count == 1
        guard boxes[range].allSatisfy({ $0 is BlockBox || $0 is CodeBlockBox }) else { return }
        editing {
            if single, let code = boxes[range.lowerBound] as? CodeBlockBox {
                let paragraphs = code.currentCode().text.components(separatedBy: "\n").map { makeBodyParagraph(text: $0) }
                replaceTopLevelBoxes(range, with: paragraphs)
                return
            }
            let text = boxes[range].compactMap { box -> String? in
                if let paragraph = box as? BlockBox { return paragraph.currentParagraph().text }
                return (box as? CodeBlockBox)?.currentCode().text
            }.joined(separator: "\n")
            let code = CodeBlock(id: BlockID.generate(), language: nil, runs: [RichTextEditorCore.TextRun(text: text)])
            replaceTopLevelBoxes(range, with: [CodeBlockBox(code: code, mapper: mapper, width: effectiveWidth)], caretAtEnd: true)
        }
    }

    func isCaretInCodeBlock() -> Bool {
        caretCodeBox() != nil
    }

    func caretCodeBox() -> CodeBlockBox? {
        if let code = activeStack(at: selFrom)?.box as? CodeBlockBox { return code }
        if let (region, _) = leafRegion(containingGlobal: selFrom),
           case let .codeLanguage(id) = region.ref {
            return stackContainingCodeBox(id: id)?.box
        }
        return nil
    }

    func caretCodeBlockLanguage() -> String? {
        caretCodeBox()?.currentCode().language
    }

    func setCodeBlockLanguage(_ language: String?) {
        guard let code = caretCodeBox() else { return }
        let normalized = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        editing {
            let start = code.nodeStart + 1
            let oldEnd = start + code.languageLength
            code.languageLayout.setText(normalized, attributes: CodeBlockBox.languageAttributes(appearance: mapper.appearance))
            recomputeSpans()
            let newEnd = start + code.languageLength
            func remap(_ position: Int) -> Int {
                if position > oldEnd { return clampGlobal(position + (newEnd - oldEnd)) }
                if position <= start { return position }
                if position >= newEnd { return newEnd }
                return start + (normalized as NSString).rangeOfComposedCharacterSequence(at: position - start).location
            }
            anchor = remap(anchor)
            head = remap(head)
        }
    }

    func wrapInBlockQuote() {
        let lo = selFrom, hi = selTo
        guard !isInsideTable(lo), !isInsideTable(hi) else { return }
        let stack = (sameOwningStack(lo, hi) ? activeStack(at: lo)?.stack : nil) ?? root
        guard let range = selectedBoxRange(in: stack.boxes) else { return }
        let model = BlockQuote(id: .generate(), children: stack.boxes[range].map { $0.currentBlock() }, collapsed: false)
        let quote = BlockQuoteBox(blockQuote: model, mapper: mapper, width: effectiveWidth)
        editing {
            stack.boxes.replaceSubrange(range, with: [quote])
            recomputeSpans()
            let caret = quote.children.boxes.first?.leafRegions().first?.globalStart ?? (quote.nodeStart + 1)
            anchor = caret; head = caret
        }
    }

    func enclosingBlockQuote(at pos: Int) -> (box: BlockQuoteBox, parentStack: BlockStack, index: Int)? {
        var result: (BlockQuoteBox, BlockStack, Int)?
        forEachEnclosingQuote(at: pos) { result = ($0, $1, $2) }
        return result
    }

    private func forEachEnclosingQuote(at position: Int, _ visit: (BlockQuoteBox, BlockStack, Int) -> Void) {
        func walk(_ stack: BlockStack, indices: Range<Int>) {
            for index in indices {
                let box = stack.boxes[index]
                if let quote = box as? BlockQuoteBox, position > box.nodeStart, position < box.nodeStart + box.nodeSize {
                    visit(quote, stack, index)
                    walk(quote.children, indices: quote.children.boxes.indices)
                } else if let table = box as? TableBlockBox, position > box.nodeStart, position < box.nodeStart + box.nodeSize {
                    for row in table.cells {
                        for cell in row { walk(cell, indices: cell.boxes.indices) }
                    }
                }
            }
        }
        guard let index = root.lastNodeIndex(startingAtOrBefore: position) else { return }
        walk(root, indices: index..<(index + 1))
    }

    func unwrapBlockQuoteLevel() {
        guard let (bqBox, parentStack, index) = enclosingBlockQuote(at: min(anchor, head)) else { return }
        guard case .blockQuote(let model) = bqBox.currentBlock() else { return }
        let childBoxes = model.children.compactMap {
            makeBox(for: $0, mapper: mapper, width: effectiveWidth)
        }
        editing {
            parentStack.boxes.replaceSubrange(index...index, with: childBoxes)
            recomputeSpans()
            let caret = childBoxes.first?.leafRegions().first?.globalStart ?? bqBox.nodeStart
            anchor = caret; head = caret
        }
    }

    func blockQuoteDepth(at pos: Int) -> Int {
        var depth = 0
        forEachEnclosingQuote(at: pos) { _, _, _ in depth += 1 }
        return depth
    }

    func makePullQuote() {
        guard let range = selectedBoxRange(in: boxes),
              boxes[range].allSatisfy({ $0 is BlockBox || $0 is PullQuoteBox }) else { return }
        func runsWithAuthor(_ quote: PullQuote) -> [RichTextEditorCore.TextRun] {
            quote.author.isEmpty ? quote.runs : quote.runs + [RichTextEditorCore.TextRun(text: "\n")] + quote.author
        }
        editing {
            if range.count == 1, let quote = boxes[range.lowerBound] as? PullQuoteBox,
               case .pullQuote(let model) = quote.currentBlock() {
                let lines = splitRunsOnNewlines(runsWithAuthor(model))
                let paragraphs = lines.isEmpty ? [makeBodyParagraph()] : lines.map { runs in
                    BlockBox(paragraph: ParagraphBlock(id: BlockID.generate(), runs: runs), mapper: mapper, width: effectiveWidth)
                }
                replaceTopLevelBoxes(range, with: paragraphs)
                return
            }
            var runs: [RichTextEditorCore.TextRun] = []
            for (index, box) in boxes[range].enumerated() {
                if index > 0 { runs.append(RichTextEditorCore.TextRun(text: "\n")) }
                if let paragraph = box as? BlockBox {
                    runs.append(contentsOf: paragraph.currentParagraph().runs)
                } else if let quote = box as? PullQuoteBox, case .pullQuote(let model) = quote.currentBlock() {
                    runs.append(contentsOf: runsWithAuthor(model))
                }
            }
            let quote = PullQuote(id: BlockID.generate(), runs: runs)
            replaceTopLevelBoxes(range, with: [PullQuoteBox(pullQuote: quote, mapper: mapper, width: effectiveWidth)], caretAtEnd: true)
        }
    }

    func splitRunsOnNewlines(_ runs: [RichTextEditorCore.TextRun]) -> [[RichTextEditorCore.TextRun]] {
        var paras: [[RichTextEditorCore.TextRun]] = [[]]
        for run in runs {
            let parts = run.text.components(separatedBy: "\n")
            for (i, part) in parts.enumerated() {
                if i > 0 { paras.append([]) }
                if !part.isEmpty { paras[paras.count - 1].append(RichTextEditorCore.TextRun(text: part, attributes: run.attributes)) }
            }
        }
        return paras.filter { !( $0.isEmpty && paras.count == 1 ) }
    }
}
