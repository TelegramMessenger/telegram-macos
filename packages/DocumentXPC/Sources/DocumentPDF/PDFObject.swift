struct PDFReference: Hashable {
    let number: Int, generation: Int
}

final class PDFStream {
    let dictionary: [String: PDFObject]
    let bytes: ArraySlice<UInt8>
    let reference: PDFReference?

    init(_ dictionary: [String: PDFObject], _ bytes: ArraySlice<UInt8>, _ reference: PDFReference?) {
        (self.dictionary, self.bytes, self.reference) = (dictionary, bytes, reference)
    }
}

enum PDFObject {
    case null, bool(Bool), number(Double), string([UInt8]), name(String), array([PDFObject]), dictionary([String: PDFObject]), stream(PDFStream), reference(PDFReference), word(String)

    var number: Double? { if case let .number(value) = self { return value } else { return nil } }
    var integer: Int? { number.flatMap { PDFCheck.whole($0, -PDFCheck.largest ... PDFCheck.largest) } }
    var name: String? { if case let .name(value) = self { return value } else { return nil } }
    var word: String? { if case let .word(value) = self { return value } else { return nil } }
    var string: [UInt8]? { if case let .string(value) = self { return value } else { return nil } }
    var reference: PDFReference? { if case let .reference(value) = self { return value } else { return nil } }
    var flag: Bool? { if case let .bool(value) = self { return value } else { return nil } }
    var isNull: Bool { if case .null = self { return true } else { return false } }
}

struct PDFLexer {
    private static let deepest = 64, mostItems = 1 << 20, mostMade = 1 << 24, longestName = 128

    let bytes: [UInt8]
    let end: Int
    let hasReferences: Bool
    var at: Int
    private(set) var made = 0
    private var most = 0

    init(_ bytes: [UInt8], at start: Int = 0, end: Int? = nil, hasReferences: Bool = false) {
        self.bytes = bytes
        self.end = min(end ?? bytes.count, bytes.count)
        self.hasReferences = hasReferences
        at = max(0, start)
    }

    static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || (9 ... 13).contains(byte) && byte != 11 || byte == 0 }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D, 0x7B, 0x7D, 0x2F, 0x25: return true
        default: return false
        }
    }

    static func hex(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30 ... 0x39: return byte - 0x30
        case 0x41 ... 0x46: return byte - 0x37
        case 0x61 ... 0x66: return byte - 0x57
        default: return nil
        }
    }

    mutating func skipSpace() {
        while at < end {
            if bytes[at] == 0x25 {
                while at < end, bytes[at] != 10, bytes[at] != 13 { at += 1 }
            } else if Self.isSpace(bytes[at]) {
                at += 1
            } else {
                return
            }
        }
    }

    func starts(with word: StaticString, at place: Int) -> Bool {
        let count = word.utf8CodeUnitCount
        guard place >= 0, place + count <= end else { return false }
        return "\(word)".utf8.enumerated().allSatisfy { bytes[place + $0.offset] == $0.element }
    }

    mutating func next(_ depth: Int = 0) -> PDFObject? {
        skipSpace()
        if depth == 0 { most = min(hasReferences ? Self.mostItems * 2 : Self.mostMade, made + Self.mostItems * 2) }
        guard at < end, depth < Self.deepest, made < most else { return nil }
        made += 1
        let byte = bytes[at]
        switch byte {
        case 0x2F: return .name(readName())
        case 0x28:
            let value = readString()
            made += value.count / 24
            return .string(value)
        case 0x3C:
            if at + 1 < end, bytes[at + 1] == 0x3C { return readDictionary(depth) }
            let value = readHex()
            made += value.count / 24
            return .string(value)
        case 0x5B: return readArray(depth)
        case 0x3E where at + 1 < end && bytes[at + 1] == 0x3E:
            at += 2
            return .word(">>")
        case 0x5D, 0x7B, 0x7D, 0x29, 0x3E:
            at += 1
            return .word(String(UnicodeScalar(byte)))
        case 0x30 ... 0x39, 0x2B, 0x2D, 0x2E: return readNumber()
        default:
            let start = at
            while at < end, !Self.isSpace(bytes[at]), !Self.isDelimiter(bytes[at]) { at += 1 }
            switch String(decoding: bytes[start ..< min(at, start + 64)], as: UTF8.self) {
            case "true": return .bool(true)
            case "false": return .bool(false)
            case "null": return .null
            case let word: return .word(word)
            }
        }
    }

    mutating func integer() -> Int? {
        skipSpace()
        let start = at
        var value = 0
        while at < end, (0x30 ... 0x39).contains(bytes[at]) {
            guard value < 1 << 36 else { return nil }
            value = value * 10 + Int(bytes[at] - 0x30)
            at += 1
        }
        return at > start ? value : nil
    }

    private mutating func readNumber() -> PDFObject {
        let start = at
        var value = 0.0, scale = 0.0, isNegative = false, isPlain = true
        while at < end {
            let byte = bytes[at]
            if (0x30 ... 0x39).contains(byte) {
                if scale == 0 { value = value * 10 + Double(byte - 0x30) } else {
                    value += Double(byte - 0x30) * scale
                    scale /= 10
                }
            } else if byte == 0x2E, scale == 0 {
                (scale, isPlain) = (0.1, false)
            } else if byte == 0x2D || byte == 0x2B {
                if at == start { isNegative = byte == 0x2D } else if bytes[at - 1] != 0x2D { break }
                isPlain = false
            } else {
                break
            }
            at += 1
        }
        if at < end, !Self.isSpace(bytes[at]), !Self.isDelimiter(bytes[at]), at - start < 2, !isPlain {
            while at < end, !Self.isSpace(bytes[at]), !Self.isDelimiter(bytes[at]) { at += 1 }
            return .word(String(decoding: bytes[start ..< min(at, start + 64)], as: UTF8.self))
        }
        if hasReferences, isPlain, value < 1e9 {
            let saved = at
            if let generation = integer(), at > saved, generation < 65536 {
                skipSpace()
                if at < end, bytes[at] == 0x52, at + 1 == end || Self.isSpace(bytes[at + 1]) || Self.isDelimiter(bytes[at + 1]) {
                    at += 1
                    return .reference(PDFReference(number: Int(value), generation: generation))
                }
            }
            at = saved
        }
        return .number(isNegative ? -value : value)
    }

    private mutating func readName() -> String {
        at += 1
        var name: [UInt8] = []
        while at < end, !Self.isSpace(bytes[at]), !Self.isDelimiter(bytes[at]) {
            if bytes[at] == 0x23, at + 2 < end, let high = Self.hex(bytes[at + 1]), let low = Self.hex(bytes[at + 2]) {
                name.append(high << 4 | low)
                at += 3
            } else {
                name.append(bytes[at])
                at += 1
            }
        }
        return String(decoding: name.prefix(Self.longestName), as: UTF8.self)
    }

    private mutating func readString() -> [UInt8] {
        at += 1
        var value: [UInt8] = [], depth = 1
        while at < end {
            let byte = bytes[at]
            at += 1
            switch byte {
            case 0x28: depth += 1
            case 0x29:
                depth -= 1
                if depth == 0 { return value }
            case 0x5C:
                guard at < end else { return value }
                let next = bytes[at]
                at += 1
                switch next {
                case 0x6E: value.append(10)
                case 0x72: value.append(13)
                case 0x74: value.append(9)
                case 0x62: value.append(8)
                case 0x66: value.append(12)
                case 13: if at < end, bytes[at] == 10 { at += 1 }
                case 10: break
                case 0x30 ... 0x37:
                    var code = Int(next - 0x30)
                    for _ in 0 ..< 2 where at < end && (0x30 ... 0x37).contains(bytes[at]) {
                        code = code * 8 + Int(bytes[at] - 0x30)
                        at += 1
                    }
                    value.append(UInt8(truncatingIfNeeded: code))
                default: value.append(next)
                }
                continue
            default: break
            }
            value.append(byte)
        }
        return value
    }

    private mutating func readHex() -> [UInt8] {
        at += 1
        var value: [UInt8] = [], high: UInt8?
        while at < end, bytes[at] != 0x3E {
            if let digit = Self.hex(bytes[at]) {
                if let first = high {
                    value.append(first << 4 | digit)
                    high = nil
                } else {
                    high = digit
                }
            }
            at += 1
        }
        at += 1
        if let high { value.append(high << 4) }
        return value
    }

    private mutating func readArray(_ depth: Int) -> PDFObject? {
        at += 1
        var values: [PDFObject] = []
        while let value = next(depth + 1) {
            if case .word("]") = value { return .array(values) }
            if case .word = value { continue }
            guard values.count < Self.mostItems else { return nil }
            values.append(value)
        }
        return depth == 0 && !values.isEmpty ? .array(values) : nil
    }

    private mutating func readDictionary(_ depth: Int) -> PDFObject? {
        at += 2
        var values: [String: PDFObject] = [:]
        while let key = next(depth + 1) {
            if case .word(">>") = key { return .dictionary(values) }
            guard case let .name(name) = key else {
                if case .word("endobj") = key { return .dictionary(values) }
                continue
            }
            let saved = at
            guard let value = next(depth + 1) else { break }
            if case let .word(word) = value {
                if word == ">>" { return .dictionary(values) }
                if word == "endobj" || word == "stream" {
                    at = saved
                    return .dictionary(values)
                }
                continue
            }
            guard values.count < Self.mostItems else { return nil }
            values[name] = value
        }
        return values.isEmpty ? nil : .dictionary(values)
    }
}
