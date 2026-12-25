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

    struct Rule {
        let name: Int
        let kind: UInt32
        let number: Int
        let pattern: Int
    }

    private struct PatternPlace {
        let source: Range<Int>
        let flags: Range<Int>
        let name: Range<Int>
        let inside: Int?
    }

    static let embedded = 0
    static let embeddedName = 1

    private let bytes: [UInt8]
    private let kind: (String) -> UInt32
    private var patterns: [PatternPlace] = []
    private var grammars: [Int] = []
    private var languages: [(name: Range<Int>, grammar: Int)] = []
    private var rules: [[Rule]?]
    private var names: [ArraySlice<UInt8>: (name: Int, kind: UInt32)] = [:]

    var patternCount: Int { patterns.count }

    init(_ bytes: [UInt8], kind: @escaping (String) -> UInt32) throws {
        (self.bytes, self.kind) = (bytes, kind)
        var reader = Reader(bytes: bytes)
        let count = try reader.word()
        patterns.reserveCapacity(count)
        for _ in 0 ..< count { patterns.append(try Self.place(of: try reader.text(), in: bytes)) }
        for _ in 0 ..< (try reader.word()) {
            grammars.append(reader.position)
            for _ in 0 ..< (try reader.byte()) {
                _ = try reader.text()
                for _ in 0 ..< (try reader.byte()) where try reader.word() >= count { throw HighlightError.pattern }
            }
        }
        for _ in 0 ..< (try reader.word()) {
            let name = try reader.text()
            _ = try reader.text()
            let grammar = try reader.word()
            guard grammars.indices.contains(grammar) else { throw HighlightError.pattern }
            languages.append((name, grammar))
        }
        rules = [[Rule]?](repeating: nil, count: grammars.count)
        guard patterns.allSatisfy({ $0.inside.map(grammars.indices.contains) ?? true }) else { throw HighlightError.pattern }
        for (name, text) in ["embedded-language", "embedded-language-name"].enumerated() { names[Array(text.utf8)[...]] = (name, kind(text)) }
    }

    func language(_ name: some Collection<UInt8>) -> Int? {
        let count = name.count
        return languages.first { $0.name.count == count && bytes[$0.name].elementsEqual(name) }?.grammar
    }

    func pattern(_ index: Int) -> Pattern {
        let place = patterns[index], flags = bytes[place.flags]
        return Pattern(source: Array(bytes[place.source]), ignoresCase: flags.contains(UInt8(ascii: "i")), isMultiline: flags.contains(UInt8(ascii: "m")), keepsLead: flags.contains(UInt8(ascii: "l")),
                       isGreedy: flags.contains(UInt8(ascii: "y")), kind: place.name.isEmpty ? 0 : kind(String(decoding: bytes[place.name], as: UTF8.self)), inside: place.inside)
    }

    mutating func rules(of grammar: Int) throws -> [Rule] {
        if let rules = rules[grammar] { return rules }
        var reader = Reader(bytes: bytes, position: grammars[grammar]), result: [Rule] = []
        for _ in 0 ..< (try reader.byte()) {
            let text = bytes[try reader.text()], known = names[text] ?? (names.count, kind(String(decoding: text, as: UTF8.self)))
            if known.name == names.count { names[text] = known }
            for number in 0 ..< (try reader.byte()) { result.append(Rule(name: known.name, kind: known.kind, number: number, pattern: try reader.word())) }
        }
        rules[grammar] = result
        return result
    }

    private static func place(of item: Range<Int>, in bytes: [UInt8]) throws -> PatternPlace {
        let slash = UInt8(ascii: "/"), comma = UInt8(ascii: ",")
        guard let start = bytes[item].firstIndex(of: slash), let end = bytes[item].lastIndex(of: slash), start < end else { throw HighlightError.pattern }
        let options = bytes[(end + 1) ..< item.upperBound]
        guard let first = options.firstIndex(of: comma), let last = options.lastIndex(of: comma), first < last, !options[(first + 1) ..< last].contains(comma) else {
            throw HighlightError.pattern
        }
        let inside = last + 1 < item.upperBound ? Int(String(decoding: options[(last + 1)...], as: UTF8.self)) : nil
        guard last + 1 == item.upperBound || inside != nil else { throw HighlightError.pattern }
        return PatternPlace(source: (start + 1) ..< end, flags: (end + 1) ..< first, name: (first + 1) ..< last, inside: inside)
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

        mutating func text() throws -> Range<Int> {
            var count = try byte()
            if count >= 254 { count = try byte() | byte() << 8 | byte() << 16 }
            guard count <= bytes.count - position else { throw HighlightError.pattern }
            position += count
            return (position - count) ..< position
        }
    }
}
