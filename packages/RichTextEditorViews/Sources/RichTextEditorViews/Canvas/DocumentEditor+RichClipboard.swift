import Foundation
import RichTextEditorCore

@available(macOS 12, *)
extension DocumentEditor {

    public func selectedFragment() -> [Block] {
        if let subTable = structuralTableFragment() { return [subTable] }
        let lo = selFrom, hi = selTo
        guard lo < hi else { return [] }
        if let (region, _) = leafRegion(containingGlobal: lo), case .quoteAuthor = region.ref,
           hi <= region.globalStart + region.length { return [] }
        return slicedBlocks(from: boxes, lo: lo, hi: hi)
    }

    private func slicedBlocks(from boxes: [CanvasBlock], lo: Int, hi: Int) -> [Block] {
        boxes.compactMap { box in
            let start = box.textStart
            let lower = max(lo, start)
            let upper = min(hi, start + box.textLength)
            let coversEmptyText = box.textLength == 0 && lo <= start && start < hi
            if let paragraph = box as? BlockBox {
                guard lower < upper || coversEmptyText else { return nil }
                var copy = paragraph.currentParagraph()
                copy.id = BlockID.generate()
                copy.runs = sliceRuns(copy.runs, fromUTF16: lower - start, toUTF16: upper - start)
                return .paragraph(copy)
            }
            if let table = box as? TableBlockBox {
                let overlaps = table.leafRegions().contains { $0.localRange(from: lo, to: hi) != nil }
                return overlaps ? table.currentBlock() : nil
            }
            if let code = box as? CodeBlockBox, lower < upper {
                let text = code.textLayout.attributedString.string as NSString
                let selected = text.substring(with: NSRange(location: lower - start, length: upper - lower))
                return .code(CodeBlock(id: BlockID.generate(), language: code.currentCode().language,
                                       runs: [TextRun(text: selected)]))
            }
            if let quote = box as? PullQuoteBox, case .pullQuote(let model) = quote.currentBlock() {
                let regions = quote.leafRegions()
                guard let body = regions.first(where: { $0.ref == .pullQuote(quote.id) }) else { return nil }
                func sliced(_ runs: [TextRun], in region: LeafTextRegion) -> [TextRun] {
                    sliceRuns(runs, fromUTF16: lo - region.globalStart, toUTF16: min(hi - region.globalStart, region.length))
                }
                let author = regions.first(where: { $0.ref == .quoteAuthor(quote.id) }).map { sliced(model.author, in: $0) } ?? []
                if lower < upper || coversEmptyText {
                    return .pullQuote(PullQuote(id: BlockID.generate(), runs: sliced(model.runs, in: body), author: author))
                }
                return author.isEmpty ? nil : .paragraph(ParagraphBlock(id: BlockID.generate(), runs: author))
            }
            if let quote = box as? BlockQuoteBox {
                if quote.collapsed {
                    return lo <= quote.nodeStart && hi >= quote.nodeStart + quote.nodeSize ? Self.reid(quote.currentBlock()) : nil
                }
                let children = slicedBlocks(from: quote.children.boxes, lo: lo, hi: hi)
                return children.isEmpty ? nil : .blockQuote(BlockQuote(id: BlockID.generate(), children: children, collapsed: false))
            }
            if let row = box as? ButtonRowBox, lo <= row.nodeStart, hi >= row.nodeStart + row.nodeSize - 2 {
                return Self.reid(row.currentBlock())
            }
            return nil
        }
    }

    func structuralTableFragment() -> Block? {
        guard let sel = tableSelection, let a = activeTable(), a.box.id == sel.table,
              case .table(let table) = a.box.currentBlock(), table.rowCount > 0, table.columnCount > 0 else { return nil }
        var selected = table
        if sel.kind.isColumn {
            let columns = sel.kind.range.filter { table.columns.indices.contains($0) }
            guard !columns.isEmpty else { return nil }
            selected.columns = columns.map { table.columns[$0] }
            selected.rows = table.rows.map { row in
                Row(id: row.id, height: row.height, isHeader: row.isHeader,
                    cells: columns.compactMap { row.cells.indices.contains($0) ? row.cells[$0] : nil })
            }
        } else {
            selected.rows = Array(table.rows[sel.kind.range.clamped(to: 0...(table.rowCount - 1))])
        }
        return Self.reid(.table(selected))
    }

    private static func reidButton(_ button: ButtonRef) -> ButtonRef {
        var copy = button
        copy.label = reidRuns(button.label)
        return copy
    }

    private static func reidRuns(_ runs: [TextRun]) -> [TextRun] {
        guard runs.contains(where: { $0.attributes.emoji != nil || $0.attributes.button != nil }) else { return runs }
        return runs.map { run in
            var copy = run
            if let emoji = copy.attributes.emoji {
                copy.attributes.emoji = EmojiRef(id: emoji.id, instanceID: BlockID.generate().rawValue, altText: emoji.altText)
            }
            copy.attributes.button = run.attributes.button.map(reidButton)
            return copy
        }
    }

    static func reid(_ block: Block) -> Block {
        switch block {
        case .paragraph(var p):
            p.id = BlockID.generate()
            p.runs = reidRuns(p.runs)
            return .paragraph(p)
        case .table(var table):
            table.id = .generate()
            table.rows = table.rows.map { row in
                let cells = row.cells.map { cell in
                    var cell = cell
                    cell.id = .generate()
                    cell.blocks = cell.blocks.map(reid)
                    return cell
                }
                return Row(id: .generate(), height: row.height, isHeader: row.isHeader, cells: cells)
            }
            return .table(table)
        case .code(var c):
            c.id = BlockID.generate()
            return .code(c)
        case .pullQuote(var pq):
            pq.id = BlockID.generate()
            pq.runs = reidRuns(pq.runs)
            pq.author = reidRuns(pq.author)
            return .pullQuote(pq)
        case .blockQuote(var bq):
            bq.id = BlockID.generate()
            bq.children = bq.children.map(reid)
            return .blockQuote(bq)
        case .buttonRow(var r):
            r.id = BlockID.generate()
            r.buttons = r.buttons.map(reidButton)
            return .buttonRow(r)
        default:
            return block
        }
    }

    public func insertFragment(_ fragment: [Block], downgradeUnsupportedActions: Bool = false) {
        guard !boxes.isEmpty else { return }
        let fragment = downgradeUnsupportedActions
            ? Document(blocks: fragment).convertingUnsupportedButtonActions().blocks
            : fragment
        let blocks: [Block] = fragment.compactMap { block -> Block? in
            switch block {
            case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow: return Self.reid(block)
            case .media, .details:
                return nil
            }
        }
        func unquoted(_ blocks: [Block]) -> [Block] {
            blocks.flatMap { if case .blockQuote(let quote) = $0 { unquoted(quote.children) } else { [$0] } }
        }
        let flat = unquoted(blocks)
        guard !flat.isEmpty else { return }

        editing(replacingSelection: true) {
            if blocks.count == 1, case let .table(fragTable) = blocks[0],
               let a = activeTable(), case let .table(existing) = a.box.currentBlock(),
               mergeTableFragment(fragTable, into: existing, at: a) {
                return
            }

            let quoted = isInsideBlockQuote(head)
            guard let pos = activeStack(at: head), quoted ? flat.allSatisfy({ switch $0 { case .paragraph, .code: true; default: false } }) : pos.stack === root, let blockBox = pos.box as? BlockBox else {
                var text = Self.plainText(of: blocks)
                switch leafRegion(containingGlobal: head)?.region.ref {
                case .code, .pullQuote: break
                default: text = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
                }
                applySelectionReplace(globalFrom: head, globalTo: head, text: text)
                return
            }
            var (prefix, suffix) = blockBox.currentParagraph().split(at: pos.local, newID: BlockID.generate())
            var spliced = quoted ? flat : blocks
            let single = spliced.count == 1
            if case .paragraph(let first) = spliced[0] {
                if single || !prefix.runs.isEmpty {
                    prefix.runs += first.runs
                    spliced[0] = .paragraph(prefix)
                }
            } else if !prefix.runs.isEmpty {
                spliced.insert(.paragraph(prefix), at: 0)
            }
            let caretOffset: Int
            if case .paragraph(let last) = spliced.last {
                caretOffset = last.utf16Count
                if !suffix.runs.isEmpty {
                    var merged = single ? last : suffix
                    merged.runs = last.runs + suffix.runs
                    spliced[spliced.count - 1] = .paragraph(merged)
                }
            } else {
                if blocks.count == 1 || !suffix.runs.isEmpty { spliced.append(.paragraph(suffix)) }
                caretOffset = 0
            }
            let inserted = spliced.map { block in
                makeBox(for: block, mapper: blockBox.mapper, width: effectiveWidth) ?? makeBodyParagraph()
            }
            pos.stack.boxes.replaceSubrange(pos.index...pos.index, with: inserted)
            recomputeSpans()
            placeCaret(inserted[inserted.count - 1].textStart + caretOffset)
        }
    }

    private func mergeTableFragment(_ frag: TableBlock, into existing: TableBlock,
                                    at a: (box: TableBlockBox, index: Int, row: Int, col: Int)) -> Bool {
        var table = existing
        if frag.columnCount == table.columnCount, !frag.rows.isEmpty {
            table.rows.insert(contentsOf: frag.rows, at: min(a.row + 1, table.rowCount))
            replaceTable(at: a.index, with: table, caretRow: a.row + 1, caretCol: a.col)
        } else if frag.rowCount == table.rowCount, !frag.columns.isEmpty {
            table.columns.insert(contentsOf: frag.columns, at: min(a.col + 1, table.columnCount))
            table.rows = zip(existing.rows, frag.rows).map { row, addition in
                var cells = row.cells
                cells.insert(contentsOf: addition.cells, at: min(a.col + 1, cells.count))
                return Row(id: row.id, height: row.height, isHeader: row.isHeader, cells: cells)
            }
            replaceTable(at: a.index, with: table, caretRow: a.row, caretCol: a.col + 1)
        } else {
            return false
        }
        return true
    }

    static func plainText(of blocks: [Block]) -> String {
        blocks.map { block -> String in
            switch block {
            case let .paragraph(p): return p.runs.map(\.text).joined()
            case let .code(c): return c.text
            case let .pullQuote(pq): return pq.text
            case let .blockQuote(bq): return plainText(of: bq.children)
            case let .table(t):
                return t.rows.map { row in
                    row.cells.map { cell in
                        cell.blocks.compactMap { if case let .paragraph(p) = $0 { return p.runs.map(\.text).joined() } else { return nil } }
                            .joined(separator: " ")
                    }.joined(separator: "\t")
                }.joined(separator: "\n")
            case .media: return ""
            case let .buttonRow(row): return row.buttons.map(\.labelText).joined(separator: " ")
            case let .details(d):
                let title = d.title.map(\.text).joined()
                let children = plainText(of: d.children)
                return title.isEmpty ? children : title + "\n" + children
            }
        }.joined(separator: "\n")
    }
}
