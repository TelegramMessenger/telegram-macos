struct USDAParser {
    private enum Token: Equatable {
        case punctuation(UInt8)
        case word(Range<Int>)
        case string(Range<Int>)
        case asset(Range<Int>)
        case path(Range<Int>)
        case end
    }

    private static let listOperations: Set<String> = ["add", "prepend", "append", "delete", "reorder"]

    private let bytes: [UInt8]
    private var offset = 0
    private var peeked: Token?
    private var layer = USDLayer()
    private var budget = USDBudget.standard

    static func layer(_ bytes: [UInt8]) throws -> USDLayer {
        var parser = USDAParser(bytes: bytes)
        try parser.parse()
        return parser.layer
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private mutating func parse() throws {
        guard bytes.starts(with: "#usda".utf8) else { throw ModelReaderError.malformed }
        if try peek() == .punctuation(UInt8(ascii: "(")) {
            layer.metadata = try metadata(depth: 0)
        }
        while try peek() != .end {
            try statement(in: 0, depth: 0)
        }
    }

    private mutating func peek() throws -> Token {
        if let peeked {
            return peeked
        }
        let token = try scan()
        peeked = token
        return token
    }

    private mutating func next() throws -> Token {
        let token = try peek()
        peeked = nil
        return token
    }

    private mutating func skipSpace() throws {
        while offset < bytes.count {
            let byte = bytes[offset]
            let following = offset + 1 < bytes.count ? bytes[offset + 1] : 0
            if ByteCursor.isSpace(byte) {
                offset += 1
            } else if byte == UInt8(ascii: "#") || (byte == UInt8(ascii: "/") && following == UInt8(ascii: "/")) {
                while offset < bytes.count, bytes[offset] != 10, bytes[offset] != 13 {
                    offset += 1
                }
            } else if byte == UInt8(ascii: "/"), following == UInt8(ascii: "*") {
                offset += 2
                while offset + 1 < bytes.count, !(bytes[offset] == UInt8(ascii: "*") && bytes[offset + 1] == UInt8(ascii: "/")) {
                    offset += 1
                }
                offset = min(bytes.count, offset + 2)
            } else {
                return
            }
        }
    }

    private mutating func scan() throws -> Token {
        try skipSpace()
        guard offset < bytes.count else { return .end }
        let byte = bytes[offset]
        if USDAParser.isPunctuation(byte) {
            offset += 1
            return .punctuation(byte)
        }
        if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
            return .string(try quoted(byte))
        }
        if byte == UInt8(ascii: "@") {
            return .asset(try delimited(UInt8(ascii: "@"), repeats: starts(3, byte) ? 3 : 1))
        }
        if byte == UInt8(ascii: "<") {
            return .path(try delimited(UInt8(ascii: ">"), repeats: 1))
        }
        let start = offset
        while offset < bytes.count {
            let next = bytes[offset]
            if ByteCursor.isSpace(next) || USDAParser.isPunctuation(next) && !(next == UInt8(ascii: ":") && isNamespace(start))
                || next == UInt8(ascii: "\"") || next == UInt8(ascii: "@") || next == UInt8(ascii: "<") || next == UInt8(ascii: "#") {
                break
            }
            offset += 1
        }
        guard offset > start else { throw ModelReaderError.malformed }
        return .word(start ..< offset)
    }

    @inline(__always)
    private static func isPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "{"), UInt8(ascii: "}"),
             UInt8(ascii: "="), UInt8(ascii: ","), UInt8(ascii: ":"), UInt8(ascii: ";"): return true
        default: return false
        }
    }

    private func isNamespace(_ start: Int) -> Bool {
        let first = bytes[start]
        let isLetter = (first | 32) >= UInt8(ascii: "a") && (first | 32) <= UInt8(ascii: "z")
        return isLetter && offset + 1 < bytes.count && !ByteCursor.isSpace(bytes[offset + 1])
    }

    private func starts(_ count: Int, _ byte: UInt8) -> Bool {
        offset + count <= bytes.count && bytes[offset ..< offset + count].allSatisfy { $0 == byte }
    }

    private mutating func delimited(_ closing: UInt8, repeats: Int) throws -> Range<Int> {
        offset += repeats
        let start = offset
        while offset < bytes.count {
            if bytes[offset] == closing, starts(repeats, closing) {
                let range = start ..< offset
                offset += repeats
                return range
            }
            offset += 1
        }
        throw ModelReaderError.malformed
    }

    private mutating func quoted(_ quote: UInt8) throws -> Range<Int> {
        let repeats = starts(3, quote) ? 3 : 1
        offset += repeats
        let start = offset
        while offset < bytes.count {
            if bytes[offset] == UInt8(ascii: "\\") {
                offset += 2
                continue
            }
            if bytes[offset] == quote, starts(repeats, quote) {
                let range = start ..< offset
                offset += repeats
                return range
            }
            offset += 1
        }
        throw ModelReaderError.malformed
    }

    private func text(_ range: Range<Int>) -> String {
        let slice = bytes[range]
        guard slice.contains(UInt8(ascii: "\\")) else { return String(decoding: slice, as: UTF8.self) }
        var result: [UInt8] = []
        var escaped = false
        for byte in slice {
            if escaped {
                result.append(byte == UInt8(ascii: "n") ? 10 : byte == UInt8(ascii: "t") ? 9 : byte)
                escaped = false
            } else if byte == UInt8(ascii: "\\") {
                escaped = true
            } else {
                result.append(byte)
            }
        }
        return String(decoding: result, as: UTF8.self)
    }

    private mutating func expect(_ character: Unicode.Scalar) throws {
        guard try next() == .punctuation(UInt8(ascii: character)) else { throw ModelReaderError.malformed }
    }

    private mutating func skip(_ character: Unicode.Scalar) throws -> Bool {
        guard try peek() == .punctuation(UInt8(ascii: character)) else { return false }
        peeked = nil
        return true
    }

    private mutating func word() throws -> String {
        guard case let .word(range) = try next() else { throw ModelReaderError.malformed }
        return text(range)
    }

    private mutating func name() throws -> String {
        switch try next() {
        case let .string(range), let .word(range): return text(range)
        default: throw ModelReaderError.malformed
        }
    }

    private mutating func statement(in parent: Int, depth: Int) throws {
        if try skip(";") {
            return
        }
        var keyword = try word()
        switch keyword {
        case "def", "over", "class":
            try prim(keyword, in: parent, depth: depth + 1)
        case "variantSet":
            try variantSet(in: parent, depth: depth + 1)
        default:
            var operation: String?
            while true {
                if USDAParser.listOperations.contains(keyword) {
                    operation = keyword
                } else if keyword != "custom" && keyword != "uniform" && keyword != "varying" && keyword != "config" {
                    break
                }
                keyword = try word()
            }
            if operation == "reorder" {
                try expect("=")
                _ = try value(depth: depth)
                return
            }
            try property(keyword, operation: operation, in: parent, depth: depth)
        }
    }

    private mutating func prim(_ specifier: String, in parent: Int, depth: Int) throws {
        guard depth < USDLayer.maxDepth else { throw ModelReaderError.tooComplex }
        var typeName = ""
        if case let .word(range) = try peek() {
            typeName = text(range)
            peeked = nil
        }
        guard case let .string(range) = try next() else { throw ModelReaderError.malformed }
        let index = try layer.child(of: parent, named: text(range), limit: USDLayer.maxPrims)
        layer.prims[index].specifier = specifier == "def" ? .define : specifier == "class" ? .abstract : .over
        layer.prims[index].typeName = typeName
        if try peek() == .punctuation(UInt8(ascii: "(")) {
            layer.prims[index].metadata = try metadata(depth: depth)
        }
        try body(of: index, depth: depth)
    }

    private mutating func body(of index: Int, depth: Int) throws {
        try expect("{")
        while !(try skip("}")) {
            try statement(in: index, depth: depth)
        }
    }

    private mutating func variantSet(in parent: Int, depth: Int) throws {
        guard depth < USDLayer.maxDepth else { throw ModelReaderError.tooComplex }
        let set = try name()
        try expect("=")
        try expect("{")
        while !(try skip("}")) {
            let variant = try name()
            let owner = layer.prims[parent].path
            let index = try layer.add(name: layer.prims[parent].name, path: owner, limit: USDLayer.maxPrims)
            layer.prims[parent].variants[set, default: [:]][variant] = index
            if try peek() == .punctuation(UInt8(ascii: "(")) {
                layer.prims[index].metadata = try metadata(depth: depth)
            }
            try body(of: index, depth: depth)
        }
    }

    private mutating func property(_ first: String, operation: String?, in prim: Int, depth: Int) throws {
        var typeName = first
        let isRelationship = first == "rel"
        if !isRelationship, try skip("[") {
            try expect("]")
            typeName += "[]"
        }
        var name = try word()
        var suffix = ""
        for candidate in [".connect", ".timeSamples", ".default"] where name.hasSuffix(candidate) {
            name.removeLast(candidate.utf8.count)
            suffix = candidate
        }
        var property = layer.prims[prim].properties[name] ?? USDProperty()
        property.isRelationship = property.isRelationship || isRelationship
        if !isRelationship {
            property.typeName = typeName
        }
        if try skip("=") {
            if suffix == ".timeSamples" {
                property.samples = try samples(depth: depth)
            } else {
                let parsed = try value(depth: depth)
                if isRelationship || suffix == ".connect" {
                    if operation != "delete" {
                        var targets = parsed.names
                        if case let .references(list) = parsed {
                            targets = list.map(\.primPath)
                        }
                        let earlier = property.targets ?? []
                        try budget.take(earlier.count)
                        property.targets = earlier + targets
                    }
                } else if case .none = parsed {
                    property.value = USDValue.none
                } else {
                    property.value = parsed
                }
            }
        }
        if try peek() == .punctuation(UInt8(ascii: "(")) {
            let metadata = try metadata(depth: depth)
            property.interpolation = metadata["interpolation"]?.text ?? property.interpolation
            if let size = metadata["elementSize"]?.double, size >= 1, size <= 4096 {
                property.elementSize = Int(size)
            }
            property.overridesDescendants = metadata["bindMaterialAs"]?.text == "strongerThanDescendants"
        }
        layer.prims[prim].properties[name] = property
    }

    private mutating func metadata(depth: Int) throws -> [String: USDValue] {
        try expect("(")
        var result: [String: USDValue] = [:]
        while !(try skip(")")) {
            if try skip(";") || skip(",") {
                continue
            }
            if case .string = try peek() {
                _ = try next()
                continue
            }
            var key = try word()
            var operation: String?
            if USDAParser.listOperations.contains(key) {
                operation = key
                key = try word()
            }
            try expect("=")
            let parsed = try value(depth: depth + 1)
            if operation == "delete" || operation == "reorder" {
                continue
            }
            switch (result[key], parsed) {
            case let (.references(old)?, .references(new)):
                try budget.take(old.count)
                result[key] = .references(old + new)
            case let (.strings(old)?, .strings(new)):
                try budget.take(old.count)
                result[key] = .strings(old + new)
            default: result[key] = parsed
            }
        }
        return result
    }

    private mutating func samples(depth: Int) throws -> [(time: Double, value: USDValue)] {
        try expect("{")
        var result: [(time: Double, value: USDValue)] = []
        while !(try skip("}")) {
            guard let time = Double(try word()), time.isFinite else { throw ModelReaderError.malformed }
            try expect(":")
            let sample = try value(depth: depth + 1)
            try budget.take(1)
            result.append((time, sample))
            _ = try skip(",")
        }
        return result.sorted { $0.time < $1.time }
    }

    private mutating func dictionary(depth: Int) throws -> USDValue {
        var result: [String: USDValue] = [:]
        while !(try skip("}")) {
            if try skip(";") || skip(",") {
                continue
            }
            var key = try name()
            if case .word = try peek() {
                key = try name()
            } else if try skip("[") {
                try expect("]")
                key = try name()
            } else if case .string = try peek() {
                key = try name()
            }
            if try skip(":") {
                result[key] = try value(depth: depth + 1)
                continue
            }
            try expect("=")
            result[key] = try value(depth: depth + 1)
        }
        return .dictionary(result)
    }

    private mutating func value(depth: Int) throws -> USDValue {
        guard depth < USDLayer.maxDepth else { throw ModelReaderError.tooComplex }
        try budget.take(1)
        switch try next() {
        case let .string(range):
            return .string(text(range))
        case let .asset(range):
            let reference = try referenceTail(asset: text(range), depth: depth)
            return reference.primPath.isEmpty ? .asset(reference.asset) : .references([reference])
        case let .path(range):
            _ = try skipLayerOffset(depth: depth)
            return .references([USDReference(primPath: text(range))])
        case let .word(range):
            if let number = decimal(range) { return .number(number) }
            let word = text(range)
            switch word {
            case "None": return .none
            case "true": return .bool(true)
            case "false": return .bool(false)
            default:
                if let number = Double(word) {
                    return .number(number)
                }
                return .string(word)
            }
        case .punctuation(UInt8(ascii: "{")):
            return try dictionary(depth: depth)
        case .punctuation(UInt8(ascii: "(")):
            return try sequence(closing: ")", depth: depth, tuple: true)
        case .punctuation(UInt8(ascii: "[")):
            return try sequence(closing: "]", depth: depth, tuple: false)
        default:
            throw ModelReaderError.malformed
        }
    }

    private mutating func referenceTail(asset: String, depth: Int) throws -> USDReference {
        var reference = USDReference(asset: asset)
        if case let .path(range) = try peek() {
            reference.primPath = text(range)
            peeked = nil
        }
        try skipLayerOffset(depth: depth)
        return reference
    }

    private mutating func skipLayerOffset(depth: Int) throws {
        if try peek() == .punctuation(UInt8(ascii: "(")) {
            var saved = self
            _ = try saved.next()
            if case let .word(range) = try saved.peek(), ["offset", "scale", "customData"].contains(saved.text(range)) {
                _ = try metadata(depth: depth + 1)
            }
        }
    }

    @inline(__always)
    private func decimal(_ word: Range<Int>) -> Double? {
        var index = word.lowerBound
        return ByteCursor.decimal(bytes, &index, limit: word.upperBound)
    }

    private mutating func number() throws -> Double? {
        guard case let .word(range) = try peek(), let number = decimal(range) else { return nil }
        try budget.take(1)
        peeked = nil
        return number
    }

    private mutating func tuple(into numbers: inout [Double]) throws -> Int? {
        guard try peek() == .punctuation(UInt8(ascii: "(")) else { return nil }
        let start = (offset: offset, budget: budget, count: numbers.count)
        try budget.take(1)
        peeked = nil
        while !(try skip(")")) {
            guard let number = try number() else {
                numbers.removeLast(numbers.count - start.count)
                (offset, budget, peeked) = (start.offset, start.budget, .punctuation(UInt8(ascii: "(")))
                return nil
            }
            numbers.append(number)
            if !(try skip(",")) {
                try expect(")")
                break
            }
        }
        return numbers.count - start.count
    }

    private mutating func sequence(closing: Unicode.Scalar, depth: Int, tuple: Bool) throws -> USDValue {
        var numbers: [Double] = []
        var strings: [String] = []
        var references: [USDReference] = []
        var width = 0
        var count = 0
        while !(try skip(closing)) {
            count += 1
            if depth + 2 < USDLayer.maxDepth {
                if let number = try number() {
                    numbers.append(number)
                    width = 1
                    if try skip(",") { continue }
                    try expect(closing)
                    break
                }
                if let size = try self.tuple(into: &numbers) {
                    width = size
                    if try skip(",") { continue }
                    try expect(closing)
                    break
                }
            }
            switch try value(depth: depth + 1) {
            case let .number(number):
                numbers.append(number)
                width = 1
            case let .bool(flag):
                numbers.append(flag ? 1 : 0)
                width = 1
            case let .numbers(values, _):
                numbers.append(contentsOf: values)
                width = values.count
            case let .string(string):
                strings.append(string)
            case let .asset(asset):
                references.append(USDReference(asset: asset))
            case let .references(list):
                references.append(contentsOf: list)
            default:
                break
            }
            if !(try skip(",")) {
                try expect(closing)
                break
            }
        }
        if !references.isEmpty {
            if references.allSatisfy({ $0.asset.isEmpty }) {
                return .strings(references.map(\.primPath))
            }
            return .references(references)
        }
        if !strings.isEmpty {
            return .strings(strings)
        }
        return .numbers(numbers, width: tuple ? count : max(1, width))
    }
}
