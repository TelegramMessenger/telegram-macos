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
                let overlaps = table.leafRegions().contains {
                    max(lo, $0.globalStart) < min(hi, $0.globalStart + $0.length)
                }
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
        switch sel.kind {
        case .rows(let range):
            selected.rows = Array(table.rows[range.clamped(to: 0...(table.rowCount - 1))])
        case .columns(let range):
            let columns = range.filter { table.columns.indices.contains($0) }
            guard !columns.isEmpty else { return nil }
            selected.columns = columns.map { table.columns[$0] }
            selected.rows = table.rows.map { row in
                Row(id: row.id, height: row.height, isHeader: row.isHeader,
                    cells: columns.compactMap { row.cells.indices.contains($0) ? row.cells[$0] : nil })
            }
        }
        return Self.reid(.table(selected))
    }

    private static func reidRuns(_ runs: [TextRun]) -> [TextRun] {
        guard runs.contains(where: { $0.attributes.emoji != nil || $0.attributes.button != nil }) else { return runs }
        return runs.map { run in
            var copy = run
            if let emoji = copy.attributes.emoji {
                copy.attributes.emoji = EmojiRef(id: emoji.id, instanceID: BlockID.generate().rawValue, altText: emoji.altText)
            }
            if var button = copy.attributes.button {
                button.label = reidRuns(button.label)
                copy.attributes.button = button
            }
            return copy
        }
    }

    static func reid(_ block: Block) -> Block {
        switch block {
        case .paragraph(var p):
            p.id = BlockID.generate()
            p.runs = reidRuns(p.runs)
            return .paragraph(p)
        case .table(let t):
            return .table(reidTable(t))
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
            bq.children = bq.children.map { reid($0) }
            return .blockQuote(bq)
        case .buttonRow(var r):
            r.id = BlockID.generate()
            r.buttons = r.buttons.map { button in
                var b = button
                b.label = reidRuns(b.label)
                return b
            }
            return .buttonRow(r)
        default:
            return block
        }
    }

    private static func reidTable(_ t: TableBlock) -> TableBlock {
        let rows = t.rows.map { row -> Row in
            let cells = row.cells.map { cell in
                var cell = cell
                cell.id = BlockID.generate()
                cell.blocks = cell.blocks.map { reid($0) }
                return cell
            }
            return Row(id: BlockID.generate(), height: row.height, isHeader: row.isHeader, cells: cells)
        }
        return TableBlock(id: BlockID.generate(), columns: t.columns, rows: rows,
                          compact: t.compact, bordered: t.bordered)
    }

    public func insertFragment(_ fragment: [Block], downgradeUnsupportedActions: Bool = false) {
        guard !boxes.isEmpty else { return }
        let fragment = downgradeUnsupportedActions
            ? Document(blocks: fragment).convertingUnsupportedButtonActions().blocks
            : fragment
        let blocks: [Block] = fragment.compactMap { block -> Block? in
            switch block {
            case .paragraph, .table, .code, .pullQuote, .blockQuote, .buttonRow: return Self.reid(block)
            case .media: return nil
            case .details: return nil
            }
        }
        func unquoted(_ blocks: [Block]) -> [Block] {
            blocks.flatMap { if case .blockQuote(let quote) = $0 { unquoted(quote.children) } else { [$0] } }
        }
        let flat = unquoted(blocks)
        guard !flat.isEmpty else { return }

        editing {
            if selFrom != selTo { applySelectionReplace(globalFrom: selFrom, globalTo: selTo, text: "") }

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
            let (prefix, suffix) = blockBox.currentParagraph().split(at: pos.local, newID: BlockID.generate())
            var spliced = quoted ? flat : blocks
            let caretOffset: Int
            if spliced.count == 1, case .paragraph(let inserted) = spliced[0] {
                var merged = prefix
                merged.runs += inserted.runs + suffix.runs
                spliced[0] = .paragraph(merged)
                caretOffset = prefix.utf16Count + inserted.utf16Count
            } else {
                if !prefix.runs.isEmpty {
                    if case .paragraph(let first) = spliced[0] {
                        var merged = prefix
                        merged.runs += first.runs
                        spliced[0] = .paragraph(merged)
                    } else {
                        spliced.insert(.paragraph(prefix), at: 0)
                    }
                }
                if case .paragraph(let last) = spliced[spliced.count - 1] {
                    if !suffix.runs.isEmpty {
                        var merged = suffix
                        merged.runs = last.runs + suffix.runs
                        spliced[spliced.count - 1] = .paragraph(merged)
                    }
                    caretOffset = last.utf16Count
                } else {
                    if blocks.count == 1 || !suffix.runs.isEmpty { spliced.append(.paragraph(suffix)) }
                    caretOffset = 0
                }
            }
            let inserted = spliced.map { block in
                makeBox(for: block, mapper: blockBox.mapper, width: effectiveWidth) ?? makeBodyParagraph()
            }
            pos.stack.boxes.replaceSubrange(pos.index...pos.index, with: inserted)
            recomputeSpans()
            let caret = inserted[inserted.count - 1].textStart + caretOffset
            anchor = caret; head = caret
        }
    }

    private func mergeTableFragment(_ frag: TableBlock, into existing: TableBlock,
                                    at a: (box: TableBlockBox, index: Int, row: Int, col: Int)) -> Bool {
        if frag.columnCount == existing.columnCount, !frag.rows.isEmpty {
            var rows = existing.rows
            rows.insert(contentsOf: frag.rows, at: min(a.row + 1, rows.count))
            replaceTable(at: a.index, with: TableBlock(id: existing.id, columns: existing.columns, rows: rows,
                                                       compact: existing.compact, bordered: existing.bordered),
                         caretRow: a.row + 1, caretCol: a.col)
            return true
        }
        if frag.rowCount == existing.rowCount, !frag.columns.isEmpty {
            var columns = existing.columns
            columns.insert(contentsOf: frag.columns, at: min(a.col + 1, columns.count))
            let rows = zip(existing.rows, frag.rows).map { row, fragRow -> Row in
                var cells = row.cells
                cells.insert(contentsOf: fragRow.cells, at: min(a.col + 1, cells.count))
                return Row(id: row.id, height: row.height, isHeader: row.isHeader, cells: cells)
            }
            replaceTable(at: a.index, with: TableBlock(id: existing.id, columns: columns, rows: rows,
                                                       compact: existing.compact, bordered: existing.bordered),
                         caretRow: a.row, caretCol: a.col + 1)
            return true
        }
        return false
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
