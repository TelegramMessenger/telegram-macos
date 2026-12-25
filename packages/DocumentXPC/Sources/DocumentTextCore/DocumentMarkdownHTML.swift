protocol DocumentHTMLCodeUnit {
    var htmlASCII: UInt8? { get }
    func appendUTF8(to buffer: inout [UInt8])
}

extension UInt8: DocumentHTMLCodeUnit {
    @inline(__always) var htmlASCII: UInt8? { self < 0x80 ? self : nil }
    @inline(__always) func appendUTF8(to buffer: inout [UInt8]) { buffer.append(self) }
}

extension Unicode.Scalar: DocumentHTMLCodeUnit {
    @inline(__always) var htmlASCII: UInt8? { value < 0x80 ? UInt8(value) : nil }
    @inline(__always) func appendUTF8(to buffer: inout [UInt8]) { for b in utf8 { buffer.append(b) } }
}

public enum DocumentMarkdownHTML {
    public struct Block: Equatable {
        public let text: String
        public let code: Bool
    }

    private enum TagKind {
        case pre, breaking, cell, script, style
    }

    private struct TagKey: Hashable {
        let a: UInt64
        let b: UInt64

        init(_ name: String) {
            var a: UInt64 = 0, b: UInt64 = 0
            for (offset, byte) in name.utf8.enumerated() {
                if offset < 8 { a = a << 8 | UInt64(byte | 0x20) } else { b = b << 8 | UInt64(byte | 0x20) }
            }
            self.a = a
            self.b = b
        }

        init(_ a: UInt64, _ b: UInt64) {
            self.a = a
            self.b = b
        }
    }

    private static let breaking: Set<String> = [
        "address", "article", "aside", "blockquote", "br", "caption", "center", "dd", "details", "dialog", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "li",
        "main", "nav", "ol", "p", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]
    private static let cells: Set<String> = ["td", "th"]
    private static let hidden: Set<String> = ["script", "style"]
    private static let named: [String: Unicode.Scalar] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "copy": "©", "reg": "®", "trade": "™", "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·", "bull": "•", "times": "×", "deg": "°", "larr": "←", "rarr": "→", "laquo": "«", "raquo": "»", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”"]

    private static let tagKinds: [TagKey: TagKind] = {
        var result: [TagKey: TagKind] = [TagKey("pre"): .pre]
        for name in breaking { result[TagKey(name)] = .breaking }
        for name in cells { result[TagKey(name)] = .cell }
        for name in hidden { result[TagKey(name)] = name == "script" ? .script : .style }
        return result
    }()

    private static let namedUTF8: [UInt64: [UInt8]] = {
        var result: [UInt64: [UInt8]] = [:]
        result.reserveCapacity(named.count)
        for (key, scalar) in named {
            result[key.utf8.reduce(0) { $0 << 8 | UInt64($1) }] = Array(scalar.utf8)
        }
        return result
    }()

    public static func blocks(_ html: String) -> [Block] {
        blocks(Array(html.utf8))
    }

    static func blocks<Units: RandomAccessCollection>(_ units: Units) -> [Block] where Units.Element: DocumentHTMLCodeUnit, Units.Index == Int {
        let count = units.count
        let ends = tagEnds(units)
        var result: [Block] = []
        var text: [UInt8] = []
        var space = false
        var code = false

        func flush() {
            if code {
                while let last = text.last, last == 0x0a || last == 0x0d { text.removeLast() }
            }
            if !text.isEmpty {
                result.append(Block(text: String(decoding: text, as: UTF8.self), code: code))
                text.removeAll(keepingCapacity: true)
            }
            space = false
        }

        func appendScalar(_ scalar: Unicode.Scalar) {
            if code {
                if !text.isEmpty || (scalar != "\n" && scalar != "\r") {
                    for b in scalar.utf8 { text.append(b) }
                }
            } else if let b = scalar.htmlASCII, isWhitespace(b) {
                space = !text.isEmpty
            } else {
                if space { text.append(0x20); space = false }
                for b in scalar.utf8 { text.append(b) }
            }
        }

        func name(at start: Int) -> (kind: TagKind?, end: Int)? {
            guard start < count, let first = units[start].htmlASCII, isLetter(first) else { return nil }
            var a = UInt64(first | 0x20)
            var b: UInt64 = 0
            var end = start + 1
            while end < count, let byte = units[end].htmlASCII, isName(byte) {
                let offset = end - start
                guard offset < 64 else { return nil }
                if offset < 8 { a = a << 8 | UInt64(byte | 0x20) } else if offset < 16 { b = b << 8 | UInt64(byte | 0x20) }
                end += 1
            }
            let kind = end - start <= 16 ? tagKinds[TagKey(a, b)] : nil
            return (kind, end)
        }

        func closing(_ kind: TagKind, from start: Int) -> Int {
            var position = start
            while position + 1 < count {
                if units[position].htmlASCII == 0x3c, units[position + 1].htmlASCII == 0x2f {
                    position += 2
                    if let candidate = name(at: position), candidate.kind == kind {
                        var close = candidate.end
                        while close < count, units[close].htmlASCII != 0x3e { close += 1 }
                        return close < count ? close + 1 : count
                    }
                } else {
                    position += 1
                }
            }
            return count
        }

        func entity(at index: Int) -> (scalar: Unicode.Scalar?, utf8: [UInt8]?, end: Int)? {
            let start = index + 1
            guard start < count, let first = units[start].htmlASCII, first != 0x3b else { return nil }
            if first == 0x23 {
                var end = start + 1
                guard end < count else { return nil }
                let second = units[end].htmlASCII
                let isHex = second == 0x78 || second == 0x58
                if isHex { end += 1 }
                if end < count, units[end].htmlASCII == 0x2b { end += 1 }
                let digitsStart = end
                let radix: UInt32 = isHex ? 16 : 10
                var value: UInt32 = 0
                var valid = true
                while end < count, end - start < 32 {
                    guard let byte = units[end].htmlASCII else { return nil }
                    if byte == 0x3b {
                        guard valid, end > digitsStart, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
                        return (scalar, nil, end + 1)
                    }
                    let digit: UInt32
                    if byte &- 0x30 < 10 {
                        digit = UInt32(byte - 0x30)
                    } else if isHex, (byte | 0x20) &- 0x61 < 6 {
                        digit = UInt32((byte | 0x20) - 0x61 + 10)
                    } else {
                        return nil
                    }
                    let (mul, o1) = value.multipliedReportingOverflow(by: radix)
                    let (sum, o2) = mul.addingReportingOverflow(digit)
                    if o1 || o2 { valid = false } else { value = sum }
                    end += 1
                }
                guard end < count, units[end].htmlASCII == 0x3b, valid, end > digitsStart, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
                return (scalar, nil, end + 1)
            }
            var key = UInt64(first)
            var end = start + 1
            while end < count, end - start < 8 {
                guard let byte = units[end].htmlASCII else { return nil }
                if byte == 0x3b {
                    guard let encoded = namedUTF8[key] else { return nil }
                    return (nil, encoded, end + 1)
                }
                key = key << 8 | UInt64(byte)
                end += 1
            }
            guard end < count, units[end].htmlASCII == 0x3b, let encoded = namedUTF8[key] else { return nil }
            return (nil, encoded, end + 1)
        }

        var index = 0
        while index < count {
            let unit = units[index]
            let ascii = unit.htmlASCII
            if ascii == 0x3c {
                if index + 3 < count, units[index + 1].htmlASCII == 0x21, units[index + 2].htmlASCII == 0x2d, units[index + 3].htmlASCII == 0x2d {
                    var p = index + 4
                    while p + 2 < count, !(units[p].htmlASCII == 0x2d && units[p + 1].htmlASCII == 0x2d && units[p + 2].htmlASCII == 0x3e) { p += 1 }
                    index = p + 2 < count ? p + 3 : count
                    continue
                }
                if index + 1 < count, units[index + 1].htmlASCII == 0x3f {
                    var p = index + 2
                    while p + 1 < count, !(units[p].htmlASCII == 0x3f && units[p + 1].htmlASCII == 0x3e) { p += 1 }
                    index = p + 1 < count ? p + 2 : count
                    continue
                }
                if index + 8 < count, units[index + 1].htmlASCII == 0x21, units[index + 2].htmlASCII == 0x5b, units[index + 3].htmlASCII == 0x43,
                   units[index + 4].htmlASCII == 0x44, units[index + 5].htmlASCII == 0x41, units[index + 6].htmlASCII == 0x54,
                   units[index + 7].htmlASCII == 0x41, units[index + 8].htmlASCII == 0x5b {
                    var p = index + 9
                    while p + 2 < count, !(units[p].htmlASCII == 0x5d && units[p + 1].htmlASCII == 0x5d && units[p + 2].htmlASCII == 0x3e) { p += 1 }
                    index = p + 2 < count ? p + 3 : count
                    continue
                }
                if index + 2 < count, units[index + 1].htmlASCII == 0x21, let b = units[index + 2].htmlASCII, isLetter(b) {
                    var p = index + 2
                    while p < count, units[p].htmlASCII != 0x3e { p += 1 }
                    index = p < count ? p + 1 : count
                    continue
                }
                let isClosing = index + 1 < count && units[index + 1].htmlASCII == 0x2f
                if let tag = name(at: index + (isClosing ? 2 : 1)), ends[tag.end] >= 0 {
                    index = Int(ends[tag.end])
                    switch tag.kind {
                    case .script, .style:
                        if !isClosing, let kind = tag.kind { index = closing(kind, from: index) }
                    case .pre:
                        flush()
                        code = !isClosing
                    case .breaking:
                        flush()
                    case .cell:
                        if !isClosing, !code, !text.isEmpty { space = true }
                    case nil:
                        break
                    }
                    continue
                }
            } else if ascii == 0x26, let decoded = entity(at: index) {
                if let encoded = decoded.utf8 {
                    if space, !code { text.append(0x20); space = false }
                    text.append(contentsOf: encoded)
                } else if let scalar = decoded.scalar {
                    appendScalar(scalar)
                }
                index = decoded.end
                continue
            }
            if code {
                if !text.isEmpty || (ascii != 0x0a && ascii != 0x0d) { unit.appendUTF8(to: &text) }
            } else if let b = ascii, isWhitespace(b) {
                space = !text.isEmpty
            } else {
                if space { text.append(0x20); space = false }
                unit.appendUTF8(to: &text)
            }
            index += 1
        }
        flush()
        return result
    }

    static func tagEnds<Units: RandomAccessCollection>(_ units: Units) -> [Int32] where Units.Element: DocumentHTMLCodeUnit, Units.Index == Int {
        var ends = [Int32](repeating: -1, count: units.count + 1)
        var end: Int32 = -1
        var close: Int32 = -1
        var double = -1
        var single = -1
        var index = units.count
        while index > 0 {
            index -= 1
            switch units[index].htmlASCII {
            case 0x3e:
                close = Int32(index + 1)
                end = close
            case 0x22:
                end = double >= 0 ? ends[double + 1] : close
                double = index
            case 0x27:
                end = single >= 0 ? ends[single + 1] : close
                single = index
            default:
                break
            }
            ends[index] = end
        }
        return ends
    }

    @inline(__always) private static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0a || byte == 0x0d || byte == 0x0c
    }

    @inline(__always) private static func isLetter(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 0x61 < 26
    }

    @inline(__always) private static func isName(_ byte: UInt8) -> Bool {
        (byte | 0x20) &- 0x61 < 26 || byte &- 0x30 < 10 || byte == 0x2d || byte == 0x3a
    }
}
