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
extension DocumentEditor {
    func selectionTouchesRange(lo: Int, hi: Int) -> Bool {
        guard selFrom <= hi else { return false }
        return selFrom == selTo ? selFrom >= lo : selTo > lo
    }

    private func forEachSelectedParagraph(_ visit: (BlockBox) -> Void) {
        let first = root.lastNodeIndex(startingAtOrBefore: selFrom) ?? 0
        for box in boxes[first...] {
            if box.nodeStart > selTo { break }
            if let paragraph = box as? BlockBox,
               selectionTouchesRange(lo: paragraph.textStart, hi: paragraph.textStart + paragraph.textLength) {
                visit(paragraph)
            }
        }
    }

    public func currentParagraphFormatState() -> ParagraphFormatState {
        var state = ParagraphFormatState()
        var paragraphs: [BlockBox] = []
        forEachSelectedParagraph { paragraphs.append($0) }
        func shared<T: Equatable>(_ values: [T]) -> T? { values.allSatisfy { $0 == values[0] } ? values.first : nil }
        let lists = paragraphs.map { paragraph in paragraph.listMembership.map { ParagraphListSelection.marker($0.marker) } ?? ParagraphListSelection.none }
        state.style = shared(paragraphs.map { $0.style })
        state.list = lists.isEmpty ? ParagraphListSelection.none : shared(lists) ?? .mixed
        state.alignment = shared(paragraphs.map { $0.paragraphAttributes.alignment }) ?? nil
        state.blockQuoteDepth = blockQuoteDepth(at: head)
        state.isPullQuote = resolveBox(at: selFrom)?.box is PullQuoteBox
        return state
    }

    public func setParagraphStyle(_ name: ParagraphStyleName) {
        guard !boxes.isEmpty else { return }
        editing {
            forEachSelectedParagraph { p in
                p.style = name
                var para = p.currentParagraph()
                para.runs = para.runs.map { run in
                    var a = run.attributes
                    a.fontSize = nil; a.fontFamily = nil
                    return TextRun(text: run.text, attributes: a)
                }
                p.layout.attributedString = mapper.attributedString(for: para)
            }
            recomputeSpans()
        }
    }

    private func selectedBoxRange(in boxes: [CanvasBlock]) -> ClosedRange<Int>? {
        let touched = boxes.indices.filter { selectionTouchesRange(lo: boxes[$0].textStart, hi: boxes[$0].textStart + boxes[$0].textLength) }
        return touched.first.map { $0...touched[touched.count - 1] }
    }

    private func replaceBoxes(_ range: ClosedRange<Int>, in stack: BlockStack, with replacement: [CanvasBlock]) {
        func textPositions() -> [Int] {
            stack.boxes[range.lowerBound...].flatMap { $0.leafRegions() }.flatMap { region -> [Int] in
                if case .codeLanguage = region.ref { return [] }
                return Array(region.globalStart...region.globalStart + region.length)
            }
        }
        let old = textPositions(), offsets = [anchor, head].map { position in old.firstIndex { $0 >= position } ?? 0 }
        stack.boxes.replaceSubrange(range, with: replacement)
        recomputeSpans()
        let new = textPositions()
        guard !new.isEmpty else { return setCaret(global: snapToRenderable(head, forward: false)) }
        anchor = new[min(offsets[0], new.count - 1)]; head = new[min(offsets[1], new.count - 1)]
    }

    public func makeCodeBlock() {
        guard let range = selectedBoxRange(in: boxes) else { return }
        guard boxes[range].allSatisfy({ $0 is BlockBox || $0 is CodeBlockBox }) else { return }
        editing {
            if range.count == 1, let code = boxes[range.lowerBound] as? CodeBlockBox {
                let paragraphs = code.currentCode().text.components(separatedBy: "\n").map { makeBodyParagraph(text: $0) }
                return replaceBoxes(range, in: root, with: paragraphs)
            }
            let text = boxes[range].compactMap { box -> String? in
                if let paragraph = box as? BlockBox { return paragraph.currentParagraph().text }
                return (box as? CodeBlockBox)?.currentCode().text
            }.joined(separator: "\n")
            let code = CodeBlock(id: BlockID.generate(), language: nil, runs: [TextRun(text: text)])
            replaceBoxes(range, in: root, with: [CodeBlockBox(code: code, mapper: mapper, width: effectiveWidth)])
        }
    }

    public func isCaretInCodeBlock() -> Bool {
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

    public func caretCodeBlockLanguage() -> String? {
        caretCodeBox()?.currentCode().language
    }

    public func setCodeBlockLanguage(_ language: String?) {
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

    public func wrapInBlockQuote() {
        let lo = selFrom, hi = selTo
        guard !isInsideTable(lo), !isInsideTable(hi) else { return }
        let stack = (sameOwningStack(lo, hi) ? activeStack(at: lo)?.stack : nil) ?? root
        guard let range = selectedBoxRange(in: stack.boxes) else { return }
        let model = BlockQuote(id: .generate(), children: stack.boxes[range].map { $0.currentBlock() }, collapsed: false)
        let quote = BlockQuoteBox(blockQuote: model, mapper: mapper, width: effectiveWidth)
        editing { replaceBoxes(range, in: stack, with: [quote]) }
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
        guard let (bqBox, parentStack, index) = enclosingBlockQuote(at: min(anchor, head)), case .blockQuote(let model) = bqBox.currentBlock() else { return }
        let childBoxes = model.children.compactMap { makeBox(for: $0, mapper: mapper, width: effectiveWidth) }
        editing { replaceBoxes(index...index, in: parentStack, with: childBoxes) }
    }

    func blockQuoteDepth(at pos: Int) -> Int {
        var depth = 0
        forEachEnclosingQuote(at: pos) { _, _, _ in depth += 1 }
        return depth
    }

    public func makePullQuote() {
        guard let range = selectedBoxRange(in: boxes),
              boxes[range].allSatisfy({ $0 is BlockBox || $0 is PullQuoteBox }) else { return }
        func runsWithAuthor(_ quote: PullQuote) -> [TextRun] {
            quote.author.isEmpty ? quote.runs : quote.runs + [TextRun(text: "\n")] + quote.author
        }
        editing {
            if range.count == 1, let quote = boxes[range.lowerBound] as? PullQuoteBox,
               case .pullQuote(let model) = quote.currentBlock() {
                let lines = splitRunsOnNewlines(runsWithAuthor(model))
                let paragraphs = lines.isEmpty ? [makeBodyParagraph()] : lines.map { runs in
                    BlockBox(paragraph: ParagraphBlock(id: BlockID.generate(), runs: runs), mapper: mapper, width: effectiveWidth)
                }
                return replaceBoxes(range, in: root, with: paragraphs)
            }
            var runs: [TextRun] = []
            for (index, box) in boxes[range].enumerated() {
                if index > 0 { runs.append(TextRun(text: "\n")) }
                if let paragraph = box as? BlockBox {
                    runs.append(contentsOf: paragraph.currentParagraph().runs)
                } else if let quote = box as? PullQuoteBox, case .pullQuote(let model) = quote.currentBlock() {
                    runs.append(contentsOf: runsWithAuthor(model))
                }
            }
            let quote = PullQuote(id: BlockID.generate(), runs: runs)
            replaceBoxes(range, in: root, with: [PullQuoteBox(pullQuote: quote, mapper: mapper, width: effectiveWidth)])
        }
    }

    func splitRunsOnNewlines(_ runs: [TextRun]) -> [[TextRun]] {
        var paras: [[TextRun]] = [[]]
        for run in runs {
            let parts = run.text.components(separatedBy: "\n")
            for (i, part) in parts.enumerated() {
                if i > 0 { paras.append([]) }
                if !part.isEmpty { paras[paras.count - 1].append(TextRun(text: part, attributes: run.attributes)) }
            }
        }
        return paras.filter { !( $0.isEmpty && paras.count == 1 ) }
    }
}
