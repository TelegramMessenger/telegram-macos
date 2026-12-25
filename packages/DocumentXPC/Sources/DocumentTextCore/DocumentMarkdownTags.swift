enum DocumentMarkdownTags {
    enum Block {
        case until([String])
        case untilBlank
    }

    private static let literal: Set<String> = ["script", "pre", "style", "textarea"]
    private static let blocks: Set<String> = [
        "address", "article", "aside", "base", "basefont", "blockquote", "body", "caption", "center", "col", "colgroup", "dd", "details", "dialog", "dir", "div", "dl",
        "dt", "fieldset", "figcaption", "figure", "footer", "form", "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hr", "html", "iframe",
        "legend", "li", "link", "main", "menu", "menuitem", "nav", "noframes", "ol", "optgroup", "option", "p", "param", "section", "source", "summary", "table", "tbody",
        "td", "tfoot", "th", "thead", "title", "tr", "track", "ul",
    ]

    static func block(_ bytes: [UInt8], at start: Int, end: Int, interruptsParagraph: Bool, _ budget: inout DocumentMarkdownBudget) throws -> Block? {
        guard start < end, bytes[start] == UInt8(ascii: "<") else { return nil }
        if bytes.starts(with: "<!--", at: start) { return .until(["-->"]) }
        if bytes.starts(with: "<?", at: start) { return .until(["?>"]) }
        if bytes.starts(with: "<!", at: start), startsData(bytes, at: start + 2) { return .until(["]]>"]) }
        if bytes.starts(with: "<!", at: start), let letter = bytes.byte(start + 2), isUppercase(letter) { return .until([">"]) }
        let closes = bytes.byte(start + 1) == UInt8(ascii: "/")
        let name = start + (closes ? 2 : 1)
        var nameEnd = name
        while nameEnd < end, nameEnd - name < 11, bytes[nameEnd].isMarkdownAlphanumeric { nameEnd += 1 }
        let tag = String(decoding: bytes[name ..< nameEnd], as: UTF8.self).lowercased()
        let ends = nameEnd == end || bytes[nameEnd].isMarkdownSpace || bytes[nameEnd] == UInt8(ascii: ">")
        if !closes, ends, literal.contains(tag) { return .until(literal.map { "</\($0)>" }) }
        if ends || bytes.starts(with: "/>", at: nameEnd), blocks.contains(tag) { return .untilBlank }
        guard !interruptsParagraph, let close = try self.end(bytes, at: start, limit: end, &budget) else { return nil }
        return bytes[close ..< end].allSatisfy(\.isMarkdownSpace) ? .untilBlank : nil
    }

    static func closes(_ block: Block, _ bytes: [UInt8], from start: Int, end: Int, _ budget: inout DocumentMarkdownBudget) throws -> Bool {
        guard case let .until(marks) = block else { return false }
        try budget.spend(end - start)
        return bytes[start ..< end].indices.contains { index in
            "<->?]".utf8.contains(bytes[index]) && marks.contains { bytes[index ..< min(index + $0.utf8.count, end)].map { $0.isMarkdownLetter ? $0 | 0x20 : $0 }.elementsEqual($0.utf8) }
        }
    }

    static func end(_ bytes: [UInt8], at start: Int, limit: Int, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        var index = start + 1
        let closes = index < limit && bytes[index] == UInt8(ascii: "/")
        if closes { index += 1 }
        guard index < limit, bytes[index].isMarkdownLetter else { return nil }
        while index < limit, bytes[index].isMarkdownAlphanumeric || bytes[index] == UInt8(ascii: "-") { index += 1 }
        func skipSpaces() -> Bool {
            let before = index
            while index < limit, bytes[index].isMarkdownSpace { index += 1 }
            return index > before
        }
        var spaced = skipSpaces()
        while !closes, spaced, index < limit, bytes[index].isMarkdownLetter || bytes[index] == UInt8(ascii: "_") || bytes[index] == UInt8(ascii: ":") {
            while index < limit, bytes[index].isMarkdownAlphanumeric || [UInt8(ascii: "_"), UInt8(ascii: ":"), UInt8(ascii: "."), UInt8(ascii: "-")].contains(bytes[index]) { index += 1 }
            let named = index
            spaced = skipSpaces()
            if index < limit, bytes[index] == UInt8(ascii: "=") {
                index += 1
                _ = skipSpaces()
                guard index < limit else { try budget.spend(limit - start); return nil }
                let quote = bytes[index]
                if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                    index += 1
                    while index < limit, bytes[index] != quote { index += 1 }
                    guard index < limit else { try budget.spend(limit - start); return nil }
                    index += 1
                } else {
                    let value = index
                    while index < limit, !bytes[index].isMarkdownSpace, !"\"'=<>`".utf8.contains(bytes[index]) { index += 1 }
                    guard index > value else { try budget.spend(index - start); return nil }
                }
                spaced = skipSpaces()
            } else if !spaced {
                index = named
            }
        }
        try budget.spend(index - start)
        if !closes, index < limit, bytes[index] == UInt8(ascii: "/") { index += 1 }
        guard index < limit, bytes[index] == UInt8(ascii: ">") else { return nil }
        return index + 1
    }

    static func markup(_ bytes: [UInt8], at start: Int, _ missing: inout Set<UInt8>, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        guard let kind = bytes.byte(start + 1), kind == UInt8(ascii: "!") || kind == UInt8(ascii: "?") else {
            return try end(bytes, at: start, limit: bytes.count, &budget)
        }
        guard kind == UInt8(ascii: "?") || !missing.contains(UInt8(ascii: "-")) else { return nil }
        let mark: UInt8, count: Int, from: Int
        if kind == UInt8(ascii: "?") {
            (mark, count, from) = (kind, 1, start + 2)
        } else if bytes.starts(with: "--", at: start + 2) {
            if bytes.starts(with: ">", at: start + 4) { return start + 5 }
            if bytes.starts(with: "->", at: start + 4) { return start + 6 }
            (mark, count, from) = (UInt8(ascii: "-"), 2, start + 4)
        } else if startsData(bytes, at: start + 2) {
            (mark, count, from) = (UInt8(ascii: "]"), 2, start + 9)
        } else if let letter = bytes.byte(start + 2), isUppercase(letter) {
            guard let space = bytes[(start + 3)...].first(where: { !isUppercase($0) }), space.isMarkdownSpace else { return nil }
            (mark, count, from) = (0, 0, start + 3)
        } else {
            return nil
        }
        return try markupEnd(bytes, from: from, mark: mark, count: count, &missing, &budget)
    }

    private static func startsData(_ bytes: [UInt8], at start: Int) -> Bool {
        bytes[min(start, bytes.count)...].prefix(7).map { $0.isMarkdownLetter ? $0 & 0xdf : $0 }.elementsEqual("[CDATA[".utf8)
    }

    private static func isUppercase(_ byte: UInt8) -> Bool { (0x41 ... 0x5a).contains(byte) }

    private static func markupEnd(_ bytes: [UInt8], from start: Int, mark: UInt8, count: Int, _ missing: inout Set<UInt8>, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        guard !missing.contains(mark) else { return nil }
        var index = start, marks = 0
        while index < bytes.count, !closes(bytes[index], marks, count) {
            marks = bytes[index] == mark ? marks + 1 : 0
            index += 1
        }
        try budget.spend(index - start)
        if index < bytes.count { return index + 1 }
        missing.insert(mark)
        return nil
    }

    private static func closes(_ byte: UInt8, _ marks: Int, _ count: Int) -> Bool {
        byte == UInt8(ascii: ">") && marks >= count && (marks - count) % (count + 1) == 0
    }
}
