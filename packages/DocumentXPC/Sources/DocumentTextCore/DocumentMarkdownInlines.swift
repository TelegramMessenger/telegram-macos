enum DocumentMarkdownStyle {
    static let emphasis: UInt = 0x1, strong: UInt = 0x2, code: UInt = 0x4, strikethrough: UInt = 0x20
    static let softBreak: UInt = 0x40, hardBreak: UInt = 0x80, html: UInt = 0x100
}

struct DocumentMarkdownPiece {
    struct Target {
        var destination: [UInt8]
        var title: [UInt8] = []
        var isImage = false
    }

    var text: [UInt8]
    var style: UInt
    var target: Target?
}

struct DocumentMarkdownInlines {
    private struct Token {
        var start: Int
        var end: Int
        var style: UInt = 0
        var isText = false
    }

    private struct Bracket {
        enum Kind { case link, image, attribute }

        let kind: Kind
        let token: Int
        let delimiters: Int
        let label: Int
        let blocksLinks: Bool
        var hasInner = false
    }

    private static let codeMark = UInt8(ascii: "`")
    private static let maximumCodeMarks = 80

    private let bytes: [UInt8]
    private var output: [UInt8] = []
    private var tokens: [Token] = []
    private var delimiters = DocumentMarkdownDelimiters()
    private var wraps: [DocumentMarkdownDelimiters.Wrap] = []
    private var brackets: [Bracket] = []
    private var isAfterLink = false
    private var targets: [Int: (end: Int, target: DocumentMarkdownPiece.Target)] = [:]
    private var codeMarks: [Int] = []
    private var hasAllCodeMarks = false
    private var parentheses: [Int: Int]?
    private var missingMarks: Set<UInt8> = []
    private var hasAt = false

    static func pieces(_ bytes: [UInt8], _ references: inout DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws -> [DocumentMarkdownPiece] {
        let trimmedEnd = bytes.markdownTrimmed(0 ..< bytes.count).upperBound
        var inlines = DocumentMarkdownInlines(trimmedEnd == bytes.count ? bytes : Array(bytes[..<trimmedEnd]))
        try inlines.read(&references, &budget)
        return inlines.pieces()
    }

    private init(_ bytes: [UInt8]) {
        self.bytes = bytes
        output.reserveCapacity(bytes.count)
    }

    private static let special: [Bool] = (0 ..< 256).map { "\n`\\&<*_~[]!^w:".utf8.contains(UInt8($0)) }

    private mutating func read(_ references: inout DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws {
        let count = bytes.count
        try budget.spend(count)
        var index = 0
        while index < count {
            var plain = index
            while plain < count {
                let b = bytes[plain]
                if b == 0x40 { hasAt = true }
                if Self.special[Int(b)] {
                    if b == 0x77 {
                        if plain + 3 < count, bytes[plain + 1] == 0x77, bytes[plain + 2] == 0x77, bytes[plain + 3] == 0x2e { break }
                    } else if b == 0x3a {
                        if plain + 2 < count, bytes[plain + 1] == 0x2f, bytes[plain + 2] == 0x2f { break }
                    } else if b == 0x21 || b == 0x5e {
                        if plain + 1 < count, bytes[plain + 1] == 0x5b { break }
                    } else {
                        break
                    }
                }
                plain += 1
            }
            if plain > index {
                var end = plain
                if plain < count, bytes[plain] == 0x0a {
                    while end > index, bytes[end - 1].isMarkdownSpace { end -= 1 }
                }
                if end > index { addText(bytes[index ..< end]) }
                index = plain
                continue
            }
            if let next = try special(at: index, &references, &budget) {
                index = next
            } else {
                addText(bytes[index ... index])
                index += 1
            }
        }
        try resolveDelimiters(from: 0, &budget)
    }

    private mutating func special(at index: Int, _ references: inout DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        switch bytes[index] {
        case 0x0a: return lineBreak(at: index)
        case UInt8(ascii: "`"): return code(at: index)
        case UInt8(ascii: "\\"):
            if bytes.byte(index + 1) == 0x0a {
                addToken("\n".utf8, style: DocumentMarkdownStyle.hardBreak)
                return index + 2
            }
            guard let escaped = bytes.markdownEscape(at: index) else { return nil }
            addText([escaped])
            return index + 2
        case UInt8(ascii: "&"):
            guard let reference = bytes.markdownReference(at: index) else { return nil }
            if reference.value == "@" { hasAt = true }
            addText(reference.value.utf8)
            return reference.end
        case UInt8(ascii: "<"): return try angle(at: index, &budget)
        case UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"): return delimiter(at: index)
        case UInt8(ascii: "["): return open(.link, at: index)
        case UInt8(ascii: "!"): return bytes.starts(with: "![", at: index) && bytes.byte(index + 2) != UInt8(ascii: "^") ? open(.image, at: index) : nil
        case UInt8(ascii: "^"): return bytes.byte(index + 1) == UInt8(ascii: "[") ? open(.attribute, at: index) : nil
        case UInt8(ascii: "]"): return try close(at: index, &references, &budget)
        case UInt8(ascii: "w"):
            guard brackets.last?.blocksLinks != true, let end = try DocumentMarkdownAutolinks.web(bytes, at: index, &budget) else { return nil }
            addLink(bytes[index ..< end], to: Array("http://".utf8) + bytes[index ..< end])
            return end
        case UInt8(ascii: ":"):
            guard brackets.last?.blocksLinks != true, let link = try DocumentMarkdownAutolinks.address(bytes, colon: index, &budget) else { return nil }
            output.removeLast(index - link.start)
            tokens[tokens.count - 1].end = output.count
            addLink(bytes[link.start ..< link.end], to: Array(bytes[link.start ..< link.end]))
            return link.end
        default: return nil
        }
    }

    private mutating func addText<Text: Collection>(_ text: Text) where Text.Element == UInt8 {
        if tokens.last?.isText != true { tokens.append(Token(start: output.count, end: output.count, isText: true)) }
        output.append(contentsOf: text)
        tokens[tokens.count - 1].end = output.count
    }

    private mutating func addToken<Text: Collection>(_ text: Text, style: UInt = 0) where Text.Element == UInt8 {
        output.append(contentsOf: text)
        tokens.append(Token(start: output.count - text.count, end: output.count, style: style))
    }

    private mutating func addLink(_ text: ArraySlice<UInt8>, to destination: [UInt8]) {
        targets[tokens.count] = (tokens.count + 1, .init(destination: destination))
        addToken(text)
    }

    private mutating func lineBreak(at index: Int) -> Int {
        let isHard = index > 1 && bytes[index - 1] == 0x20 && bytes[index - 2] == 0x20
        addToken((isHard ? "\n" : " ").utf8, style: isHard ? DocumentMarkdownStyle.hardBreak : DocumentMarkdownStyle.softBreak)
        return bytes[(index + 1)...].firstIndex { !$0.isMarkdownBlank } ?? bytes.count
    }

    private mutating func code(at index: Int) -> Int {
        let start = bytes[index...].firstIndex { $0 != Self.codeMark } ?? bytes.count
        guard let close = closingCode(start - index, from: start) else {
            addText(bytes[index ..< start])
            return start
        }
        var text = bytes[start ..< close].map { $0 == 0x0a ? 0x20 : $0 }
        if text.count > 1, text.first == 0x20, text.last == 0x20, text.contains(where: { $0 != 0x20 }) { text = Array(text.dropFirst().dropLast()) }
        addToken(text, style: DocumentMarkdownStyle.code)
        return close + start - index
    }

    private mutating func closingCode(_ length: Int, from start: Int) -> Int? {
        guard length <= Self.maximumCodeMarks else { return nil }
        if hasAllCodeMarks {
            guard !codeMarks.isEmpty, codeMarks[length] > start else { return nil }
        }
        if codeMarks.isEmpty { codeMarks = [Int](repeating: 0, count: Self.maximumCodeMarks + 1) }
        var end = start
        while let mark = bytes[end...].firstIndex(of: Self.codeMark) {
            end = bytes[mark...].firstIndex { $0 != Self.codeMark } ?? bytes.count
            if end - mark <= Self.maximumCodeMarks { codeMarks[end - mark] = mark }
            if end - mark == length { return mark }
        }
        hasAllCodeMarks = true
        return nil
    }

    private mutating func angle(at index: Int, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        if let link = DocumentMarkdownAutolinks.bracketed(bytes, at: index) {
            let text = bytes.markdownDecoded(link.text)
            addLink(text[...], to: (link.isMail ? Array("mailto:".utf8) : []) + text)
            return link.text.upperBound + 1
        }
        guard let end = try DocumentMarkdownTags.markup(bytes, at: index, &missingMarks, &budget) else { return nil }
        addToken(bytes[index ..< end], style: DocumentMarkdownStyle.html)
        return end
    }

    private mutating func delimiter(at index: Int) -> Int {
        let mark = bytes[index], end = bytes[index...].firstIndex { $0 != mark } ?? bytes.count
        guard mark != UInt8(ascii: "~") || end - index <= 2 else {
            addText(bytes[index ..< end])
            return end
        }
        addToken(bytes[index ..< end])
        let tilde = UInt8(ascii: "~")
        let before = bytes[..<index].lastIndex { $0 != tilde }.map { $0 + 1 } ?? 0
        let after = bytes[end...].firstIndex { $0 != tilde } ?? bytes.count
        delimiters.add(mark, length: end - index, before: bytes.scalar(before: before), after: bytes.scalar(at: after), token: tokens.count - 1)
        return end
    }

    private mutating func open(_ kind: Bracket.Kind, at index: Int) -> Int {
        let label = index + (kind == .link ? 1 : 2)
        addToken(bytes[index ..< label])
        if kind != .image { isAfterLink = false }
        if !brackets.isEmpty { brackets[brackets.count - 1].hasInner = true }
        brackets.append(Bracket(kind: kind, token: tokens.count - 1, delimiters: delimiters.count, label: label, blocksLinks: kind != .attribute || brackets.last?.blocksLinks == true))
        return label
    }

    private mutating func close(at index: Int, _ references: inout DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        guard let bracket = brackets.popLast() else { return nil }
        guard bracket.kind != .link || !isAfterLink else { return nil }
        if bracket.kind == .attribute { return try closeAttribute(bracket, at: index, references, &budget) }
        guard let (destination, title, end) = try target(bracket, close: index, &references, &budget) else { return nil }
        tokens[bracket.token].end = tokens[bracket.token].start
        try resolveDelimiters(from: bracket.delimiters, &budget)
        tokens.append(Token(start: output.count, end: output.count))
        targets[bracket.token] = (tokens.count, .init(destination: destination, title: title, isImage: bracket.kind == .image))
        if bracket.kind == .link { isAfterLink = true }
        return end
    }

    private mutating func closeAttribute(_ bracket: Bracket, at index: Int, _ references: DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        let end: Int
        if let label = DocumentMarkdownLinks.label(bytes, at: index + 1) {
            end = label.upperBound + 1
            try budget.spend(label.count)
            guard references.hasAttribute(bytes[label]) else {
                addText("]".utf8)
                return end
            }
        } else {
            guard bytes.byte(index + 1) == UInt8(ascii: "("), let close = closingParenthesis(index + 1) else { return nil }
            end = DocumentMarkdownLinks.label(bytes, at: close + 1).map { $0.upperBound + 1 } ?? close + 1
            try budget.spend(end - close)
        }
        tokens[bracket.token].end = tokens[bracket.token].start
        try resolveDelimiters(from: bracket.delimiters, &budget)
        tokens.append(Token(start: output.count, end: output.count))
        wraps.append(.init(opener: bracket.token, closer: tokens.count - 1, style: 0, length: 0))
        return end
    }

    private func target(_ bracket: Bracket, close: Int, _ references: inout DocumentMarkdownReferences, _ budget: inout DocumentMarkdownBudget) throws -> (destination: [UInt8], title: [UInt8], end: Int)? {
        if let link = DocumentMarkdownLinks.inline(bytes, at: close + 1, &budget) { return link }
        var label = bracket.label ..< close, end = close + 1
        if let full = DocumentMarkdownLinks.label(bytes, at: close + 1) {
            end = full.upperBound + 1
            if !bytes[full].allSatisfy(\.isMarkdownSpace) { label = full }
        }
        guard label.lowerBound > close || !bracket.hasInner, label.count <= DocumentMarkdownLinks.maximumLabel else { return nil }
        try budget.spend(label.count)
        return references.target(bytes[label]).map { ($0.destination, $0.title, end) }
    }

    private mutating func closingParenthesis(_ open: Int) -> Int? {
        if let parentheses { return parentheses[open] }
        var pairs: [Int: Int] = [:], opened: [Int] = [], index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "(") { opened.append(index) }
            if bytes[index] == UInt8(ascii: ")"), let start = opened.popLast() { pairs[start] = index }
            index += bytes.markdownEscape(at: index) == nil ? 1 : 2
        }
        parentheses = pairs
        return pairs[open]
    }

    private mutating func resolveDelimiters(from bottom: Int, _ budget: inout DocumentMarkdownBudget) throws {
        try delimiters.resolve(from: bottom, &budget) { wrap in
            tokens[wrap.opener].end -= wrap.length
            tokens[wrap.closer].start += wrap.length
            wraps.append(wrap)
        }
    }

    private func pieces() -> [DocumentMarkdownPiece] {
        if wraps.isEmpty, targets.isEmpty, tokens.count == 1, tokens[0].style == 0 {
            let token = tokens[0]
            guard token.end > token.start else { return [] }
            let text = token.start == 0 && token.end == output.count ? output : Array(output[token.start ..< token.end])
            let piece = DocumentMarkdownPiece(text: text, style: 0, target: nil)
            return hasAt ? Self.linkingMail(piece) : [piece]
        }
        let hasWraps = !wraps.isEmpty
        let hasTargets = !targets.isEmpty
        var starts: [Int: UInt] = [:], ends: [Int: UInt] = [:]
        if hasWraps {
            for wrap in wraps {
                starts[wrap.opener + 1, default: 0] |= wrap.style
                ends[wrap.closer, default: 0] |= wrap.style
            }
        }
        var result: [DocumentMarkdownPiece] = []
        result.reserveCapacity(tokens.count)
        var index = 0, wrapped: UInt = 0, joins = false
        while index < tokens.count {
            let link = hasTargets ? targets[index] : nil
            let end = link?.end ?? index + 1
            var style = tokens[index].style
            if hasWraps, starts[index] != nil || ends[index] != nil {
                wrapped = wrapped & ~(ends[index] ?? 0) | (starts[index] ?? 0)
                joins = false
            }
            style |= wrapped
            let isPlain = link == nil && tokens[end - 1].style == 0
            if end == index + 1 {
                let token = tokens[index]
                index = end
                if token.start < token.end {
                    if isPlain, joins {
                        result[result.count - 1].text.append(contentsOf: output[token.start ..< token.end])
                    } else {
                        result.append(DocumentMarkdownPiece(text: Array(output[token.start ..< token.end]), style: style, target: link?.target))
                    }
                    joins = isPlain
                } else if link?.target.isImage == true {
                    result.append(DocumentMarkdownPiece(text: [0xef, 0xbf, 0xbc], style: style, target: link?.target))
                    joins = false
                }
                continue
            }
            var text: [UInt8] = []
            for token in tokens[index ..< end] where token.style & (DocumentMarkdownStyle.softBreak | DocumentMarkdownStyle.hardBreak) == 0 || link == nil {
                text.append(contentsOf: output[token.start ..< token.end])
            }
            if text.isEmpty, link?.target.isImage == true { text = [0xef, 0xbf, 0xbc] }
            index = end
            guard !text.isEmpty else { continue }
            if isPlain, joins {
                result[result.count - 1].text.append(contentsOf: text)
            } else {
                result.append(DocumentMarkdownPiece(text: text, style: style, target: link?.target))
            }
            joins = isPlain
        }
        guard hasAt else { return result }
        var linked: [DocumentMarkdownPiece] = []
        linked.reserveCapacity(result.count)
        for piece in result { Self.appendLinkingMail(piece, to: &linked) }
        return linked
    }

    private static func linkingMail(_ piece: DocumentMarkdownPiece) -> [DocumentMarkdownPiece] {
        var result: [DocumentMarkdownPiece] = []
        appendLinkingMail(piece, to: &result)
        return result
    }

    private static func appendLinkingMail(_ piece: DocumentMarkdownPiece, to pieces: inout [DocumentMarkdownPiece]) {
        let plain = DocumentMarkdownStyle.code | DocumentMarkdownStyle.html
        guard piece.target == nil, piece.style & plain == 0, piece.text.contains(UInt8(ascii: "@")) else {
            pieces.append(piece)
            return
        }
        var start = 0
        func part(_ range: Range<Int>, _ target: DocumentMarkdownPiece.Target? = nil) {
            if !range.isEmpty { pieces.append(DocumentMarkdownPiece(text: Array(piece.text[range]), style: piece.style, target: target)) }
        }
        while let mail = DocumentMarkdownAutolinks.mail(piece.text, after: start) {
            part(start ..< mail.range.lowerBound)
            part(mail.range, .init(destination: (mail.hasScheme ? [] : Array("mailto:".utf8)) + piece.text[mail.range]))
            start = mail.range.upperBound
        }
        part(start ..< piece.text.count)
    }
}
