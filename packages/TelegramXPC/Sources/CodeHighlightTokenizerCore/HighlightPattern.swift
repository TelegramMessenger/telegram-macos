struct ByteSet: Hashable {
    static let empty = ByteSet()
    static let all = ByteSet { _ in true }
    static let spaces = ByteSet { (9 ... 13).contains($0) || $0 == 32 }
    static let digits = ByteSet { (48 ... 57).contains($0) }
    static let words = ByteSet { digits[$0] || (65 ... 90).contains($0) || (97 ... 122).contains($0) || $0 == 95 }
    static let separators = ByteSet { $0 == 10 || $0 == 12 || $0 == 13 }

    private var bits = SIMD4<UInt64>()

    init() {}

    init(_ byte: UInt8, ignoresCase: Bool) {
        insert(byte)
        guard ignoresCase, (65 ... 90).contains(byte) || (97 ... 122).contains(byte) else { return }
        insert(byte ^ 32)
    }

    init(where contains: (UInt8) -> Bool) {
        for byte in UInt8.min ... .max where contains(byte) { insert(byte) }
    }

    init(_ range: ClosedRange<UInt8>) {
        for byte in range { insert(byte) }
    }

    init(of bytes: ArraySlice<UInt8>) {
        for byte in bytes { insert(byte) }
    }

    subscript(byte: UInt8) -> Bool { bits[Int(byte >> 6)] >> UInt64(byte & 63) & 1 == 1 }

    var inverted: ByteSet {
        var set = self
        set.bits = ~bits
        return set
    }

    var count: Int { bits[0].nonzeroBitCount + bits[1].nonzeroBitCount + bits[2].nonzeroBitCount + bits[3].nonzeroBitCount }

    var only: UInt8? {
        guard count == 1 else { return nil }
        for place in 0 ..< 4 where bits[place] != 0 { return UInt8(place << 6 + bits[place].trailingZeroBitCount) }
        return nil
    }

    var ignoringCase: ByteSet {
        let upper: UInt64 = 0x07ff_fffe
        var set = self
        set.bits[1] = bits[1] & ~upper | bits[1] >> 32 & upper
        return set
    }

    static func == (left: ByteSet, right: ByteSet) -> Bool {
        left.bits[0] == right.bits[0] && left.bits[1] == right.bits[1] && left.bits[2] == right.bits[2] && left.bits[3] == right.bits[3]
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(bits[0] ^ bits[1] &* 0x9e37_79b9_7f4a_7c15 ^ bits[2] &* 0xc2b2_ae3d_27d4_eb4f ^ bits[3] &* 0x1656_67b1_9e37_79f9)
    }

    @inline(__always)
    func forEach(_ body: (Int) -> Void) {
        for word in 0 ..< 4 {
            var rest = bits[word]
            if rest == .max {
                for byte in word << 6 ..< (word + 1) << 6 { body(byte) }
            } else {
                while rest != 0 {
                    body(word << 6 + rest.trailingZeroBitCount)
                    rest &= rest - 1
                }
            }
        }
    }

    mutating func insert(_ byte: UInt8) { bits[Int(byte >> 6)] |= 1 << UInt64(byte & 63) }

    static func | (left: ByteSet, right: ByteSet) -> ByteSet {
        var set = left
        set.bits |= right.bits
        return set
    }

    static func & (left: ByteSet, right: ByteSet) -> ByteSet {
        var set = left
        set.bits &= right.bits
        return set
    }

    static func lowered(_ byte: UInt8) -> UInt8 { (65 ... 90).contains(byte) ? byte + 32 : byte }
}

enum HighlightError: Error {
    case pattern
    case limit
}

enum HighlightNode {
    case bytes(ByteSet)
    case sequence([HighlightNode])
    case choice([HighlightNode], isShared: Bool)
    indirect case group(Int, HighlightNode)
    indirect case look(HighlightNode, isNegative: Bool)
    indirect case whole(HighlightNode)
    indirect case loop(HighlightNode, least: Int, most: Int, isGreedy: Bool)
    case reference(Int)
    case textStart, textEnd, lineStart, lineEnd, wordEdge, wordInside
}

struct HighlightPatternParser {
    private static let deepest = 200

    private let source: [UInt8]
    private let ignoresCase: Bool
    private let isMultiline: Bool
    private var position = 0
    private var depth = 0
    private(set) var groups = 0
    private(set) var references = Set<Int>()

    init(_ source: [UInt8], ignoresCase: Bool, isMultiline: Bool) {
        (self.source, self.ignoresCase, self.isMultiline) = (HighlightEscapes.widened(source), ignoresCase, isMultiline)
    }

    mutating func parse() throws -> HighlightNode {
        let node = try parseChoice()
        guard position == source.count, references.allSatisfy({ $0 <= groups }) else { throw HighlightError.pattern }
        return node
    }

    private func peek(_ offset: Int = 0) -> UInt8? { position + offset < source.count ? source[position + offset] : nil }

    private mutating func take(_ first: Unicode.Scalar, _ second: Unicode.Scalar? = nil) -> Bool {
        guard peek() == UInt8(ascii: first), second.map({ peek(1) == UInt8(ascii: $0) }) ?? true else { return false }
        position += second == nil ? 1 : 2
        return true
    }

    private mutating func parseChoice() throws -> HighlightNode {
        depth += 1
        defer { depth -= 1 }
        guard depth <= Self.deepest else { throw HighlightError.pattern }
        var choices: [HighlightNode] = [], items: [HighlightNode] = []
        while let byte = peek(), byte != UInt8(ascii: ")") {
            if byte == UInt8(ascii: "|") {
                position += 1
                choices.append(joined(items))
                items = []
            } else if try !parseLoop(byte, &items) {
                try items.append(parseItem(byte))
            }
        }
        return choices.isEmpty ? joined(items) : .choice(choices + [joined(items)], isShared: false)
    }

    private func joined(_ items: [HighlightNode]) -> HighlightNode { items.count == 1 ? items[0] : .sequence(items) }

    private mutating func parseItem(_ byte: UInt8) throws -> HighlightNode {
        position += 1
        switch byte {
        case UInt8(ascii: "("): return try parseGroup()
        case UInt8(ascii: "["): return try parseSet()
        case UInt8(ascii: "\\"): return try parseEscape()
        case UInt8(ascii: "."): return .bytes(ByteSet.separators.inverted)
        case UInt8(ascii: "^"): return isMultiline ? .lineStart : .textStart
        case UInt8(ascii: "$"): return isMultiline ? .lineEnd : .textEnd
        default: return literal(byte)
        }
    }

    private func literal(_ byte: UInt8) -> HighlightNode { .bytes(ByteSet(byte, ignoresCase: ignoresCase)) }

    private mutating func parseGroup() throws -> HighlightNode {
        var kind: (HighlightNode) -> HighlightNode = { $0 }
        if take("?", ":") {
        } else if take("?", "=") {
            kind = { .look($0, isNegative: false) }
        } else if take("?", "!") {
            kind = { .look($0, isNegative: true) }
        } else if peek() == UInt8(ascii: "?") || peek() == UInt8(ascii: "*") {
            throw HighlightError.pattern
        } else {
            groups += 1
            let group = groups
            kind = { .group(group, $0) }
        }
        let node = try parseChoice()
        guard take(")") else { throw HighlightError.pattern }
        return kind(node)
    }

    private mutating func parseLoop(_ byte: UInt8, _ items: inout [HighlightNode]) throws -> Bool {
        let start = position
        var least = 0, most = Int.max
        position += 1
        switch byte {
        case UInt8(ascii: "*"): break
        case UInt8(ascii: "+"): least = 1
        case UInt8(ascii: "?"): most = 1
        case UInt8(ascii: "{"):
            guard let range = parseRange() else {
                position = start
                return false
            }
            (least, most) = range
        default:
            position = start
            return false
        }
        let isLazy = take("?"), isWhole = take("+")
        guard let body = items.popLast(), least <= most else { throw HighlightError.pattern }
        switch body {
        case .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: throw HighlightError.pattern
        default: break
        }
        let loop = HighlightNode.loop(body, least: least, most: most, isGreedy: !isLazy)
        items.append(isWhole ? .whole(loop) : loop)
        return true
    }

    private mutating func parseRange() -> (Int, Int)? {
        guard let least = parseNumber() else { return nil }
        var most = least
        if take(",") { most = parseNumber() ?? Int.max }
        return take("}") ? (least, most) : nil
    }

    private mutating func parseNumber() -> Int? {
        let digits = source[position...].prefix { ByteSet.digits[$0] }
        guard !digits.isEmpty, digits.count < 7 else { return nil }
        position += digits.count
        return digits.reduce(0) { $0 * 10 + Int($1 - 48) }
    }

    private func className(_ byte: UInt8) -> ByteSet? {
        switch byte {
        case UInt8(ascii: "s"): return .spaces
        case UInt8(ascii: "S"): return ByteSet.spaces.inverted
        case UInt8(ascii: "d"): return .digits
        case UInt8(ascii: "D"): return ByteSet.digits.inverted
        case UInt8(ascii: "w"): return .words
        case UInt8(ascii: "W"): return ByteSet.words.inverted
        default: return nil
        }
    }

    private mutating func parseEscape() throws -> HighlightNode {
        guard let byte = peek() else { throw HighlightError.pattern }
        if let set = className(byte) {
            position += 1
            return .bytes(set)
        }
        switch byte {
        case UInt8(ascii: "b"), UInt8(ascii: "B"):
            position += 1
            return byte == UInt8(ascii: "b") ? .wordEdge : .wordInside
        case UInt8(ascii: "1") ... UInt8(ascii: "9"):
            position += 1
            references.insert(Int(byte - 48))
            return .reference(Int(byte - 48))
        default:
            return try literal(parseByte())
        }
    }

    private mutating func parseByte() throws -> UInt8 {
        guard let byte = peek() else { throw HighlightError.pattern }
        position += 1
        switch byte {
        case UInt8(ascii: "n"): return 10
        case UInt8(ascii: "r"): return 13
        case UInt8(ascii: "t"): return 9
        case UInt8(ascii: "f"): return 12
        case UInt8(ascii: "b"): return 8
        case UInt8(ascii: "u"): return byte
        case UInt8(ascii: "x"):
            guard let high = peek().flatMap(HighlightEscapes.digit), let low = peek(1).flatMap(HighlightEscapes.digit) else { throw HighlightError.pattern }
            position += 2
            return UInt8(high << 4 | low)
        default:
            guard !ByteSet.words[byte] || byte == UInt8(ascii: "_") else { throw HighlightError.pattern }
            return byte
        }
    }

    private mutating func parseSet() throws -> HighlightNode {
        let isInverted = take("^")
        var set = ByteSet.empty, isEmpty = true
        while let byte = peek(), byte != UInt8(ascii: "]") || isEmpty {
            if byte == UInt8(ascii: "\\"), let members = peek(1).flatMap(className) {
                position += 2
                set = set | members
            } else {
                guard byte != UInt8(ascii: "-") || isEmpty || peek(1) == UInt8(ascii: "]"), !(byte == UInt8(ascii: "[") && peek(1).map(":.=".utf8.contains) == true) else {
                    throw HighlightError.pattern
                }
                let first = try parseMember()
                if peek() == UInt8(ascii: "-"), let next = peek(1), next != UInt8(ascii: "]") {
                    position += 1
                    let last = try parseMember()
                    guard peek() != UInt8(ascii: "-") || peek(1) == UInt8(ascii: "]") else { throw HighlightError.pattern }
                    let range = ignoresCase ? (ByteSet.lowered(first), ByteSet.lowered(last)) : (first, last)
                    guard range.0 <= range.1 else { throw HighlightError.pattern }
                    set = set | ByteSet(range.0 ... range.1)
                } else {
                    set = set | ByteSet(first, ignoresCase: ignoresCase)
                }
            }
            isEmpty = false
        }
        guard take("]") else { throw HighlightError.pattern }
        let members = isInverted ? set.inverted : set
        return .bytes(ignoresCase ? members.ignoringCase : members)
    }

    private mutating func parseMember() throws -> UInt8 {
        guard let byte = peek() else { throw HighlightError.pattern }
        position += 1
        return byte == UInt8(ascii: "\\") ? try parseByte() : byte
    }
}
