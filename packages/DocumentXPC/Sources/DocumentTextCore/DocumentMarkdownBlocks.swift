struct DocumentMarkdownBlock {
    enum Kind {
        case document, quote, item, paragraph, thematicBreak, table, row, cell, indentedCode
        case list(marker: UInt8)
        case heading(level: Int)
        case fencedCode(mark: UInt8, length: Int, indent: Int)
        case html(DocumentMarkdownTags.Block)
    }

    var kind: Kind
    var parent: Int
    var value = 0
    var width = 0
    var children = 0
    var isPastTable = false
    var isRemoved = false
    var columns: [Int] = []
    var info: [UInt8] = []
    var content: [UInt8] = []
}

struct DocumentMarkdownBlocks {
    private(set) var blocks = [DocumentMarkdownBlock(kind: .document, parent: 0)]
    private(set) var references: DocumentMarkdownReferences
    private var open = [0]
    private(set) var fencedLines: Set<Int> = []
    private(set) var fencePrefixes: [Int: Int] = [:]
    private(set) var linesAreValid = true
    private var collectFencedLines = false
    private var lineIndex = 0
    private var lineStart = 0

    init(
        _ bytes: [UInt8],
        _ budget: inout DocumentMarkdownBudget,
        collectFencedLines: Bool = false,
        compact: Bool = true,
        validateLine: ((String, Int?) -> Bool)? = nil
    ) throws {
        self.collectFencedLines = collectFencedLines
        references = DocumentMarkdownReferences(limit: bytes.count)
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: 0x0a) ?? bytes.count
            try budget.spend(end - start + open.count)
            lineStart = start
            var line = DocumentMarkdownLine(bytes, from: start, to: end)
            try read(&line, &budget)

            if let validateLine {
                let rawLine = String(decoding: bytes[start..<end], as: UTF8.self)
                if !validateLine(rawLine, fencePrefixes[lineIndex]) {
                    linesAreValid = false
                }
            }

            if collectFencedLines, compact, blocks.count > 4096 {
                try budget.spend(open.count)
                blocks = open.enumerated().map { position, index in
                    var block = blocks[index]
                    block.parent = max(0, position - 1)
                    return block
                }
                open = Array(blocks.indices)
            }
            start = end + 1
            lineIndex += 1
        }
        try close(to: 1, &budget)
    }

    private var tip: Int { open[open.count - 1] }

    private func isParagraph(_ index: Int) -> Bool {
        if case .paragraph = blocks[index].kind { return true }
        return false
    }

    private mutating func read(_ line: inout DocumentMarkdownLine, _ budget: inout DocumentMarkdownBudget) throws {
        var depth = 1
        while depth < open.count, let isOpen = continues(open[depth], &line) {
            guard isOpen else {
                if collectFencedLines, case .fencedCode = blocks[open[depth]].kind {
                    fencedLines.insert(lineIndex)
                    fencePrefixes[lineIndex] = line.offset - lineStart
                }
                return try close(to: depth, &budget)
            }
            depth += 1
        }
        let canContinueParagraph = isParagraph(tip)
        let isLazy = canContinueParagraph && depth < open.count
        var opened = false
        while !line.isBlank, let opening = try opening(line, in: open[depth - 1], keepsParagraph: canContinueParagraph && !opened, &budget) {
            if case let .setext(level) = opening {
                try references.take(from: &blocks[tip].content, &budget)
                guard !blocks[tip].content.isEmpty else { break }
                blocks[tip].kind = .heading(level: level)
                return open.removeLast(1)
            }
            if case let .table(columns, header) = opening { return try startTable(columns, header, &budget) }
            if !holds(open[depth - 1], opening) { depth -= 1 }
            try close(to: depth, &budget)
            guard try start(opening, &line, &budget) else { return }
            depth = open.count
            opened = true
        }
        if isLazy, !opened, !line.isBlank { return line.appendRest(to: &blocks[tip].content) }
        if case .list = blocks[open[depth - 1]].kind, !line.isBlank { depth -= 1 }
        try close(to: depth, &budget)
        try addText(line, &budget)
    }

    private func holds(_ index: Int, _ opening: Opening) -> Bool {
        switch (blocks[index].kind, opening) {
        case (.paragraph, _), (.table, _): return false
        case let (.list(character), .item(marker)): return character == marker.character
        case (.list, _): return false
        default: return true
        }
    }

    private func continues(_ index: Int, _ line: inout DocumentMarkdownLine) -> Bool? {
        switch blocks[index].kind {
        case .document, .list, .html(.until):
            return true
        case .paragraph, .table, .html(.untilBlank):
            return line.isBlank ? nil : true
        case .quote:
            guard !line.isIndented, line.first == UInt8(ascii: ">") else { return nil }
            line.skipQuoteMark()
        case .item:
            if line.indent >= blocks[index].width {
                line.skip(columns: blocks[index].width)
            } else {
                guard line.isBlank, blocks[index].children > 0 else { return nil }
                line.skipIndent()
            }
        case .indentedCode:
            guard line.isIndented || line.isBlank else { return nil }
            line.skip(columns: min(line.indent, DocumentMarkdownLine.tab))
        case let .fencedCode(mark, length, indent):
            if !line.isIndented, let closing = line.fence(minimum: length), closing.mark == mark, line.isBlank(from: closing.end) { return false }
            line.skip(columns: min(line.indent, indent))
        case .heading, .thematicBreak, .row, .cell:
            return nil
        }
        return true
    }

    private enum Opening {
        case quote, thematicBreak, indentedCode
        case heading(level: Int)
        case setext(level: Int)
        case fence(mark: UInt8, length: Int)
        case html(DocumentMarkdownTags.Block)
        case item(DocumentMarkdownLine.Marker)
        case table([Int], header: [[UInt8]])
    }

    private mutating func opening(_ line: DocumentMarkdownLine, in index: Int, keepsParagraph: Bool, _ budget: inout DocumentMarkdownBudget) throws -> Opening? {
        let isParagraph = isParagraph(index)
        switch blocks[index].kind {
        case .indentedCode, .fencedCode, .html: return nil
        default: break
        }
        guard !line.isIndented else { return keepsParagraph ? nil : .indentedCode }
        if line.first == UInt8(ascii: ">") { return .quote }
        if let level = line.headingLevel { return .heading(level: level) }
        if let fence = line.fence(minimum: 3), fence.mark != UInt8(ascii: "`") || !line.bytes[fence.end ..< line.end].contains(fence.mark) {
            return .fence(mark: fence.mark, length: fence.end - line.text)
        }
        if let html = try DocumentMarkdownTags.block(line.bytes, at: line.text, end: line.end, interruptsParagraph: isParagraph, &budget) { return .html(html) }
        if isParagraph, let level = line.setextLevel { return .setext(level: level) }
        if line.isThematicBreak { return .thematicBreak }
        if let marker = line.marker(interruptsParagraph: isParagraph) { return .item(marker) }
        guard isParagraph, !blocks[index].isPastTable, let columns = DocumentMarkdownTable.alignments(line.bytes, line.text ..< line.end) else { return nil }
        let content = blocks[index].content
        let header = DocumentMarkdownTable.cells(content, DocumentMarkdownTable.lastLine(content))
        blocks[index].isPastTable = header.count != columns.count
        return blocks[index].isPastTable ? nil : .table(columns, header: header)
    }

    private mutating func start(_ opening: Opening, _ line: inout DocumentMarkdownLine, _ budget: inout DocumentMarkdownBudget) throws -> Bool {
        switch opening {
        case .quote:
            line.skipQuoteMark()
            try add(.quote)
            return true
        case .indentedCode:
            line.skip(columns: DocumentMarkdownLine.tab)
            try add(.indentedCode)
            return true
        case let .html(block):
            try add(.html(block))
            return true
        case let .item(marker):
            if case .list = blocks[tip].kind {} else {
                try add(.list(marker: marker.character))
                blocks[tip].value = marker.number
            }
            let list = tip
            try add(.item)
            blocks[tip].value = blocks[list].value
            blocks[list].value += 1
            blocks[tip].width = line.skipMarker(marker)
            return true
        case let .fence(mark, length):
            if collectFencedLines {
                fencedLines.insert(lineIndex)
                fencePrefixes[lineIndex] = line.offset - lineStart
            }
            try add(.fencedCode(mark: mark, length: length, indent: line.text - line.offset))
            let info = line.bytes.markdownTrimmed(line.text + length ..< line.end)
            blocks[tip].info = line.bytes.markdownUnescaped(info)
        case .thematicBreak:
            try add(.thematicBreak)
            open.removeLast()
        case let .heading(level):
            try add(.heading(level: level))
            blocks[tip].content = line.headingText(level: level)
            open.removeLast()
        case .setext, .table:
            break
        }
        return false
    }

    private mutating func addText(_ line: DocumentMarkdownLine, _ budget: inout DocumentMarkdownBudget) throws {
        switch blocks[tip].kind {
        case .fencedCode:
            if collectFencedLines {
                fencedLines.insert(lineIndex)
                fencePrefixes[lineIndex] = line.offset - lineStart
            }
            return line.appendRest(to: &blocks[tip].content)
        case .indentedCode:
            return line.appendRest(to: &blocks[tip].content)
        case let .html(block):
            line.appendRest(to: &blocks[tip].content)
            if try DocumentMarkdownTags.closes(block, line.bytes, from: line.offset, end: line.end, &budget) { open.removeLast() }
            return
        case .paragraph where !line.isBlank:
            return line.appendText(to: &blocks[tip].content)
        case .table where !line.isBlank:
            let cells = DocumentMarkdownTable.cells(line.bytes, line.text ..< line.end)
            guard cells.isEmpty else { return try addRow(cells, .row) }
            open.removeLast()
        default:
            break
        }
        guard !line.isBlank else { return }
        try add(.paragraph)
        line.appendText(to: &blocks[tip].content)
    }

    private mutating func startTable(_ columns: [Int], _ header: [[UInt8]], _ budget: inout DocumentMarkdownBudget) throws {
        let paragraph = open.removeLast()
        let lastLine = DocumentMarkdownTable.lastLine(blocks[paragraph].content)
        blocks[paragraph].content = DocumentMarkdownTable.unescaped(blocks[paragraph].content[..<lastLine.lowerBound])
        removeIfEmpty(paragraph)
        try add(.table)
        blocks[tip].columns = columns
        try addRow(header, .row)
    }

    private mutating func removeIfEmpty(_ index: Int) {
        guard blocks[index].content.isEmpty else { return }
        blocks[index].isRemoved = true
        blocks[blocks[index].parent].children -= 1
    }

    private mutating func addRow(_ cells: [[UInt8]], _ kind: DocumentMarkdownBlock.Kind) throws {
        let table = tip
        try add(kind)
        blocks[tip].value = blocks[table].value
        blocks[table].value += 1
        for column in blocks[table].columns.indices {
            try add(.cell)
            blocks[tip].value = column
            if column < cells.count { blocks[tip].content = cells[column] }
            open.removeLast()
        }
        open.removeLast()
    }

    private mutating func add(_ kind: DocumentMarkdownBlock.Kind) throws {
        guard blocks.count <= DocumentMarkdownBudget.maximumBlocks else { throw DocumentMarkdownRefusal.tooLarge }
        guard open.count <= DocumentMarkdownBudget.maximumDepth + 1 else { throw DocumentMarkdownRefusal.tooDeep }
        let parent = tip
        blocks[parent].children += 1
        open.append(blocks.count)
        blocks.append(DocumentMarkdownBlock(kind: kind, parent: parent))
    }

    private mutating func close(to depth: Int, _ budget: inout DocumentMarkdownBudget) throws {
        while open.count > depth {
            let index = open.removeLast()
            guard isParagraph(index) else { continue }
            try references.take(from: &blocks[index].content, &budget)
            removeIfEmpty(index)
        }
    }
}
