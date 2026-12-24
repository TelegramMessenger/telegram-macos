struct HighlightGrammars {
    struct Pattern {
        let source: [UInt8]
        let ignoresCase: Bool
        let isMultiline: Bool
        let keepsLead: Bool
        let isGreedy: Bool
        let kind: UInt32
        let inside: Int?
    }

    struct Token {
        let name: Int
        let kind: UInt32
        let patterns: [Int]
    }

    static let embedded = 0
    static let embeddedName = 1

    private(set) var patterns: [Pattern] = []
    private(set) var grammars: [[Token]] = []
    private(set) var languages: [String: Int] = [:]

    init(_ bytes: [UInt8], kind: (String) -> UInt32) throws {
        var reader = Reader(bytes: bytes), names = ["embedded-language": Self.embedded, "embedded-language-name": Self.embeddedName]
        for _ in 0 ..< (try reader.word()) { patterns.append(try Self.pattern(try reader.text(), kind)) }
        for _ in 0 ..< (try reader.word()) {
            var tokens: [Token] = []
            for _ in 0 ..< (try reader.byte()) {
                let text = String(decoding: try reader.text(), as: UTF8.self), name = names[text] ?? names.count
                names[text] = name
                let indices = try (0 ..< (try reader.byte())).map { _ in try reader.word() }
                guard indices.allSatisfy(patterns.indices.contains) else { throw HighlightError.pattern }
                tokens.append(Token(name: name, kind: kind(text), patterns: indices))
            }
            grammars.append(tokens)
        }
        for _ in 0 ..< (try reader.word()) {
            let name = String(decoding: try reader.text(), as: UTF8.self)
            _ = try reader.text()
            let grammar = try reader.word()
            if languages[name] == nil { languages[name] = grammar }
        }
        guard languages.values.allSatisfy(grammars.indices.contains), patterns.allSatisfy({ $0.inside.map(grammars.indices.contains) ?? true }) else { throw HighlightError.pattern }
    }

    private static func pattern(_ item: [UInt8], _ kind: (String) -> UInt32) throws -> Pattern {
        guard let start = item.firstIndex(of: UInt8(ascii: "/")), let end = item.lastIndex(of: UInt8(ascii: "/")), start < end else { throw HighlightError.pattern }
        let options = item[(end + 1)...].split(separator: UInt8(ascii: ","), omittingEmptySubsequences: false)
        guard options.count == 3 else { throw HighlightError.pattern }
        let flags = options[0], inside = String(decoding: options[2], as: UTF8.self)
        guard inside.isEmpty || Int(inside) != nil else { throw HighlightError.pattern }
        return Pattern(source: Array(item[(start + 1) ..< end]), ignoresCase: flags.contains(UInt8(ascii: "i")), isMultiline: flags.contains(UInt8(ascii: "m")), keepsLead: flags.contains(UInt8(ascii: "l")),
                       isGreedy: flags.contains(UInt8(ascii: "y")), kind: kind(String(decoding: options[1], as: UTF8.self)), inside: Int(inside))
    }

    private struct Reader {
        let bytes: [UInt8]
        var position = 0

        mutating func byte() throws -> Int {
            guard position < bytes.count else { throw HighlightError.pattern }
            position += 1
            return Int(bytes[position - 1])
        }

        mutating func word() throws -> Int { try byte() | byte() << 8 }

        mutating func text() throws -> [UInt8] {
            var count = try byte()
            if count >= 254 { count = try byte() | byte() << 8 | byte() << 16 }
            guard count <= bytes.count - position else { throw HighlightError.pattern }
            position += count
            return Array(bytes[(position - count) ..< position])
        }
    }
}
