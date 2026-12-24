struct HighlightTokenizer {
    private struct Rematch {
        let name: Int
        let pattern: Int
        var reach: Int
    }

    private struct Search {
        var text = 0
        var start = 0
        var end = 0
        var match: HighlightMatch?
    }

    private struct Part {
        let node: Int
        let start: Int
    }

    private struct Cursor {
        var list = -1
        var node = 0
        var position = 0
    }

    private static let deepest = 32
    private static let budget = 20_000_000
    private static let mostNodes = 1 << 18

    private let grammars: HighlightGrammars
    private var tables = HighlightTables()
    private var programs: [HighlightProgram?]
    private var searches: [Search]
    private var texts = 0
    private var matcher = HighlightMatcher()
    private var tokens = HighlightTokens()
    private var depth = 0

    init(_ grammars: HighlightGrammars) {
        self.grammars = grammars
        programs = [HighlightProgram?](repeating: nil, count: grammars.patterns.count)
        searches = [Search](repeating: Search(), count: grammars.patterns.count * 2)
    }

    mutating func tokenize(_ text: [UInt8], language: String) throws -> (tokens: HighlightTokens, list: Int) {
        (tokens, depth, matcher.budget) = (HighlightTokens(), 0, Self.budget)
        defer { tokens = HighlightTokens() }
        guard let (grammar, fixed) = resolve(language) else { return (tokens, tokens.makeList(text: text.count)) }
        let list = try tokenize(text, grammar)
        var named: Int?
        try highlightEmbedded(list, 0, text, fixed, &named)
        return (tokens, list)
    }

    private func resolve(_ language: String) -> (Int, Int?)? {
        if let grammar = grammars.languages[language] { return (grammar, nil) }
        var host: Int?
        for split in language.indices where language[split] == "-" {
            guard let prefix = grammars.languages[String(language[..<split])] else { continue }
            if let suffix = grammars.languages[String(language[language.index(after: split)...])] { return (prefix, suffix) }
            host = host ?? prefix
        }
        return host.map { ($0, nil) }
    }

    private mutating func descend<Result>(_ body: (inout HighlightTokenizer) throws -> Result) throws -> Result {
        guard depth < Self.deepest else { throw HighlightError.limit }
        depth += 1
        defer { depth -= 1 }
        return try body(&self)
    }

    private mutating func tokenize(_ text: [UInt8], _ grammar: Int) throws -> Int {
        matcher.forgetText()
        texts += 1
        return try tokenize(text, 0 ..< text.count, grammar)
    }

    private mutating func tokenize(_ text: [UInt8], _ range: Range<Int>, _ grammar: Int) throws -> Int {
        try descend {
            let list = $0.tokens.makeList(text: range.count)
            var rematch: Rematch?
            let present = range.count < 256 ? ByteSet.all : ByteSet(of: text[range])
            $0.matcher.budget -= range.count >> 4
            try $0.match(text, range, present, grammar, list, list, range.lowerBound, &rematch)
            return list
        }
    }

    private mutating func program(_ index: Int) throws -> HighlightProgram {
        if let program = programs[index] { return program }
        let pattern = grammars.patterns[index]
        let program = try HighlightProgram(pattern.source, ignoresCase: pattern.ignoresCase, isMultiline: pattern.isMultiline, keepsLead: pattern.keepsLead, tables: &tables)
        programs[index] = program
        return program
    }

    private mutating func search(_ index: Int, _ text: [UInt8], _ range: Range<Int>) throws -> HighlightMatch? {
        let program = try program(index), slot = index * 2 + (range.upperBound == text.count ? 1 : 0), last = searches[slot]
        let next = last.match?.range.lowerBound ?? .max
        if last.text == texts, last.end == range.upperBound, last.start < next, range.lowerBound < next {
            let match = try matcher.match(program, tables.bytes, text, range, through: max(last.start, range.lowerBound))
            if range.lowerBound < last.start { searches[slot] = Search(text: texts, start: range.lowerBound, end: range.upperBound, match: match ?? last.match) }
            return match ?? last.match
        }
        let match = try matcher.match(program, tables.bytes, text, range, through: range.upperBound)
        searches[slot] = Search(text: texts, start: range.lowerBound, end: range.upperBound, match: match)
        return match
    }

    private mutating func find(_ index: Int, _ text: [UInt8], _ range: Range<Int>) throws -> Range<Int>? {
        guard let match = try search(index, text, range) else { return nil }
        guard let lead = match.lead else { return match.range }
        let start = match.range.lowerBound + lead.count
        guard start <= range.upperBound else { throw HighlightError.pattern }
        return start ..< (lead.count <= match.range.count ? match.range.upperBound : range.upperBound)
    }

    private mutating func match(_ text: [UInt8], _ range: Range<Int>, _ present: ByteSet, _ grammar: Int, _ list: Int, _ start: Int, _ offset: Int, _ rematch: inout Rematch?) throws {
        guard depth < Self.deepest else { throw HighlightError.limit }
        depth += 1
        defer { depth -= 1 }
        for token in grammars.grammars[grammar] {
            for (number, index) in token.patterns.enumerated() {
                if let rematch, rematch.pattern == number, rematch.name == token.name { return }
                guard matcher.budget > 0, tokens.nodes.count < Self.mostNodes else { throw HighlightError.limit }
                guard try program(index).canMatch(present) else { continue }
                var node = tokens[start].next, position = offset
                while node != list {
                    matcher.budget -= 1
                    if let rematch, position >= rematch.reach { break }
                    if tokens.length(of: list) > range.count { return }
                    if tokens[node].isToken {
                        (position, node) = (position + tokens[node].length, tokens[node].next)
                        continue
                    }
                    guard try replace(text, range, present, grammar, list, token, number, index, &node, &position, &rematch) else { break }
                    (position, node) = (position + tokens[node].length, tokens[node].next)
                }
            }
        }
    }

    private mutating func replace(_ text: [UInt8], _ range: Range<Int>, _ present: ByteSet, _ grammar: Int, _ list: Int, _ token: HighlightGrammars.Token, _ number: Int, _ index: Int,
                                  _ node: inout Int, _ position: inout Int, _ rematch: inout Rematch?) throws -> Bool {
        let pattern = grammars.patterns[index]
        var count = 1, end = position + tokens[node].length
        let found: Range<Int>
        if pattern.isGreedy {
            guard let match = try find(index, text, position ..< range.upperBound), match.lowerBound < range.upperBound else { return false }
            while match.lowerBound >= end {
                matcher.budget -= 1
                (position, node) = (end, tokens[node].next)
                end += tokens[node].length
            }
            if tokens[node].isToken { return true }
            var last = tokens[node].next
            while last != list, end < match.upperBound || !tokens[last].isToken {
                (count, end, last) = (count + 1, end + tokens[last].length, tokens[last].next)
            }
            found = match
        } else {
            guard let match = try find(index, text, position ..< end) else { return true }
            found = match
        }
        matcher.budget -= 4 * count
        if let reach = rematch?.reach, end > reach { rematch?.reach = end }
        var previous = tokens[node].previous
        if found.lowerBound > position {
            previous = tokens.insert(.init(length: found.lowerBound - position), after: previous, in: list)
            position = found.lowerBound
        }
        tokens.remove(count, after: previous, in: list)
        let children = try pattern.inside.map { try tokenize(text, found, $0) } ?? tokens.makeList(text: found.count)
        node = tokens.insert(.init(length: found.count, name: token.name, kind: pattern.kind == 0 ? token.kind : pattern.kind, children: children), after: previous, in: list)
        if end > found.upperBound { tokens.insert(.init(length: end - found.upperBound), after: node, in: list) }
        if count > 1 {
            var nested: Rematch? = Rematch(name: token.name, pattern: number, reach: end)
            try match(text, range, present, grammar, list, previous, position, &nested)
            if let reach = rematch?.reach, let further = nested?.reach, further > reach { rematch?.reach = further }
        }
        return true
    }

    private mutating func highlightEmbedded(_ list: Int, _ start: Int, _ text: [UInt8], _ fixed: Int?, _ named: inout Int?) throws {
        var node = tokens.first(in: list), position = start, content: [UInt8] = [], parts: [Part] = [], language: Int?
        while node != list {
            let item = tokens[node], range = position ..< (position + item.length)
            if item.isToken, item.name == HighlightGrammars.embedded {
                let grammar = fixed ?? named
                if grammar != language {
                    try highlight(&parts, &content, language)
                    language = grammar
                }
                if language != nil {
                    parts.append(Part(node: node, start: content.count))
                    content += text[range]
                }
            } else if item.isToken {
                if item.name == HighlightGrammars.embeddedName, fixed == nil {
                    named = grammars.languages[String(decoding: text[range].map(ByteSet.lowered), as: UTF8.self)]
                }
                try highlightEmbedded(item.children, position, text, fixed, &named)
            }
            (position, node) = (range.upperBound, item.next)
        }
        try highlight(&parts, &content, language)
    }

    private mutating func highlight(_ parts: inout [Part], _ content: inout [UInt8], _ language: Int?) throws {
        guard !parts.isEmpty, let language else { return }
        let list = try tokenize(content, language)
        var cursors: [Cursor] = []
        for part in parts {
            guard tokens.nodes.count < Self.mostNodes else { throw HighlightError.limit }
            tokens.replaceChildren(of: part.node, with: slice(list, 0, part.start ..< (part.start + tokens[part.node].length), &cursors, 0))
        }
        (parts, content) = ([], [])
    }

    private mutating func slice(_ list: Int, _ start: Int, _ range: Range<Int>, _ cursors: inout [Cursor], _ level: Int) -> Int {
        let result = tokens.makeList()
        if cursors.count == level { cursors.append(Cursor()) }
        if cursors[level].list != list { cursors[level] = Cursor(list: list, node: tokens.first(in: list), position: start) }
        var tail = result, cursor = cursors[level]
        while cursor.node != list, cursor.position < range.upperBound {
            var item = tokens[cursor.node]
            let end = cursor.position + item.length, shared = max(cursor.position, range.lowerBound) ..< max(range.lowerBound, min(end, range.upperBound))
            if !shared.isEmpty {
                item.length = shared.count
                if item.isToken { item.children = slice(item.children, cursor.position, shared, &cursors, level + 1) }
                tail = tokens.insert(item, after: tail, in: result)
            }
            guard end <= range.upperBound else { break }
            (cursor.position, cursor.node) = (end, tokens[cursor.node].next)
        }
        cursors[level] = cursor
        return result
    }
}
