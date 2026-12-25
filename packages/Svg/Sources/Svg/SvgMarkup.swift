private let svgAttrSpecial: [UInt8] = (0 ..< 256).map { b in
    b >= 128 || (b < 32 && b != 9 && b != 10 && b != 13) || b == 34 || b == 38 || b == 39 || b == 60 ? 1 : 0
}

struct SvgMarkup {
    typealias Attributes = [(name: Range<Int>, value: Range<Int>)]

    enum Event {
        case start(Range<Int>, Attributes), end(Range<Int>), text(Range<Int>, isEscaped: Bool)
    }

    private static let depth = 256

    private let bytes: [UInt8]
    private let start: Int
    private var index: Int
    private var open: [Range<Int>] = []
    private var scratchAttributes: Attributes = []
    private var seenNames = Set<SvgText>()
    private var hasRoot = false, hasDoctype = false, knowsEntities = false, hasNonAscii = false

    private init(_ bytes: [UInt8], start: Int, hasNonAscii: Bool = false) {
        (self.bytes, self.start, index, self.hasNonAscii) = (bytes, start, start, hasNonAscii)
    }

    static func read(_ bytes: [UInt8], _ visit: (Event) -> Bool) -> Bool {
        var isAscii = false
        return read(bytes, isAscii: &isAscii, visit)
    }

    static func read(_ bytes: [UInt8], isAscii: inout Bool, _ visit: (Event) -> Bool) -> Bool {
        let isMarked = bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF
        var reader = SvgMarkup(bytes, start: isMarked ? 3 : 0, hasNonAscii: isMarked)
        let ok = reader.read(visit)
        isAscii = !reader.hasNonAscii
        return ok
    }

    static func decoded(_ text: SvgText, isEscaped: Bool = true) -> [UInt8] {
        var result: [UInt8] = [], index = text.startIndex
        let end = text.endIndex
        result.reserveCapacity(text.count)
        while index < end {
            let b = text[index]
            if b == 13 {
                result.append(10)
                index &+= (index + 1 < end && text[index + 1] == 10) ? 2 : 1
            } else if isEscaped, b == UInt8(ascii: "&"), let close = text[index...].firstIndex(of: UInt8(ascii: ";")), let scalar = referenceScalar(text[(index + 1) ..< close]) {
                for u in scalar.utf8 { result.append(u) }
                index = close + 1
            } else {
                result.append(b)
                index &+= 1
            }
        }
        return result
    }

    private static func referenceScalar(_ name: SvgText) -> Unicode.Scalar? {
        guard let first = name.first else { return nil }
        if first == UInt8(ascii: "#") {
            let isHex = name.count >= 2 && name[name.startIndex + 1] == UInt8(ascii: "x")
            var place = name.startIndex + (isHex ? 2 : 1)
            let end = name.endIndex
            guard place < end else { return nil }
            var code: UInt32 = 0
            if isHex {
                while place < end {
                    let b = name[place], digit: UInt32
                    if b >= 48 && b <= 57 { digit = UInt32(b - 48) }
                    else if b >= 97 && b <= 102 { digit = UInt32(b - 87) }
                    else if b >= 65 && b <= 70 { digit = UInt32(b - 55) }
                    else { return nil }
                    let (shifted, overflow) = code.multipliedReportingOverflow(by: 16)
                    let (sum, addOverflow) = shifted.addingReportingOverflow(digit)
                    if overflow || addOverflow { return nil }
                    code = sum
                    place += 1
                }
            } else {
                while place < end {
                    let d = name[place] &- 48
                    guard d <= 9 else { return nil }
                    let (tens, overflow) = code.multipliedReportingOverflow(by: 10)
                    let (sum, addOverflow) = tens.addingReportingOverflow(UInt32(d))
                    if overflow || addOverflow { return nil }
                    code = sum
                    place += 1
                }
            }
            guard let scalar = Unicode.Scalar(code), code == 9 || code == 10 || code == 13 || code >= 32, code != 0xFFFE, code != 0xFFFF else { return nil }
            return scalar
        }
        switch name.count {
        case 2:
            if name[name.startIndex + 1] == UInt8(ascii: "t") {
                if first == UInt8(ascii: "l") { return "<" }
                if first == UInt8(ascii: "g") { return ">" }
            }
        case 3:
            if first == UInt8(ascii: "a") && name[name.startIndex + 1] == UInt8(ascii: "m") && name[name.startIndex + 2] == UInt8(ascii: "p") { return "&" }
        case 4:
            if first == UInt8(ascii: "q") && name.starts("quot".utf8, at: name.startIndex) { return "\"" }
            if first == UInt8(ascii: "a") && name.starts("apos".utf8, at: name.startIndex) { return "'" }
        default: break
        }
        return nil
    }

    private func byte(_ at: Int) -> UInt8 { at < bytes.count ? bytes[at] : 0 }

    private func starts<S: Collection>(_ prefix: S, at place: Int) -> Bool where S.Element == UInt8 {
        guard bytes.count - place >= prefix.count else { return false }
        var i = place
        for target in prefix {
            if bytes[i] != target { return false }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    private func rangesEqual(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
        guard a.count == b.count else { return false }
        var i = a.lowerBound, j = b.lowerBound
        let end = a.upperBound
        while i < end {
            if bytes[i] != bytes[j] { return false }
            i &+= 1; j &+= 1
        }
        return true
    }

    private mutating func read(_ visit: (Event) -> Bool) -> Bool {
        let end = bytes.count
        while index < end {
            if bytes[index] != UInt8(ascii: "<") {
                let start = index
                if open.isEmpty {
                    while index < end, bytes[index] != UInt8(ascii: "<") {
                        guard Self.isSpace(bytes[index]) else { return false }
                        index &+= 1
                    }
                    continue
                }
                while index < end {
                    let b = bytes[index]
                    if b == UInt8(ascii: "<") { break }
                    if b < 32 {
                        guard Self.isSpace(b) else { return false }
                        index &+= 1
                    } else if b == UInt8(ascii: "&") {
                        var pos = index
                        guard validateReference(from: &pos, limit: end) else { return false }
                        index = pos
                    } else if b == UInt8(ascii: "]"), index + 2 < end, bytes[index + 1] == UInt8(ascii: "]"), bytes[index + 2] == UInt8(ascii: ">") {
                        return false
                    } else {
                        if b >= 128 { hasNonAscii = true }
                        index &+= 1
                    }
                }
                guard visit(.text(start ..< index, isEscaped: true)) else { return false }
                continue
            }
            index &+= 1
            guard index < end else { return false }
            switch bytes[index] {
            case UInt8(ascii: "?"):
                hasNonAscii = true
                let isFirst = index == start + 1
                index &+= 1
                let target = name()
                guard !target.isEmpty, Self.isSpace(byte(index)) || starts("?>".utf8, at: index), let content = skip(past: "?>"), isPlain(content) else { return false }
                let targetSlice = bytes[target]
                if targetSlice.isWord("xml") {
                    guard isFirst, targetSlice.equals("xml"), Self.isDeclaration(content) else { return false }
                }
            case UInt8(ascii: "!"):
                hasNonAscii = true
                guard declaration(visit) else { return false }
            case UInt8(ascii: "/"):
                index &+= 1
                let name = name()
                space()
                guard index < end, bytes[index] == UInt8(ascii: ">"), let expected = open.last, rangesEqual(expected, name), visit(.end(name)) else { return false }
                open.removeLast()
                index &+= 1
            default:
                guard element(visit) else { return false }
            }
        }
        return hasRoot && open.isEmpty
    }

    private mutating func element(_ visit: (Event) -> Bool) -> Bool {
        let name = name()
        guard !name.isEmpty, !(hasRoot && open.isEmpty), open.count <= Self.depth else { return false }
        hasRoot = true
        scratchAttributes.removeAll(keepingCapacity: true)
        var usesSet = false
        let end = bytes.count
        while index < end {
            let hasSpace = space()
            guard index < end else { return false }
            let byte = bytes[index]
            if byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/") {
                index &+= byte == UInt8(ascii: "/") ? 2 : 1
                guard index <= end, bytes[index - 1] == UInt8(ascii: ">"), visit(.start(name, scratchAttributes)) else { return false }
                if byte == UInt8(ascii: "/") { return visit(.end(name)) }
                open.append(name)
                return true
            }
            let attribute = self.name()
            guard hasSpace, !attribute.isEmpty, let value = attributeValue() else { return false }
            if usesSet {
                guard seenNames.insert(bytes[attribute]).inserted else { return false }
            } else if scratchAttributes.count < 8 {
                for existing in scratchAttributes where rangesEqual(existing.name, attribute) { return false }
            } else {
                usesSet = true
                seenNames.removeAll(keepingCapacity: true)
                for existing in scratchAttributes { seenNames.insert(bytes[existing.name]) }
                guard seenNames.insert(bytes[attribute]).inserted else { return false }
            }
            scratchAttributes.append((attribute, value))
        }
        return false
    }

    private mutating func attributeValue() -> Range<Int>? {
        space()
        let end = bytes.count
        guard index < end, bytes[index] == UInt8(ascii: "=") else { return nil }
        index &+= 1
        space()
        guard index < end else { return nil }
        let quote = bytes[index]
        guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") else { return nil }
        let start = index &+ 1
        var place = start
        let table = svgAttrSpecial
        while place < end {
            while place &+ 4 <= end,
                  (table[Int(bytes[place])] | table[Int(bytes[place &+ 1])] | table[Int(bytes[place &+ 2])] | table[Int(bytes[place &+ 3])]) == 0 {
                place &+= 4
            }
            while place < end, table[Int(bytes[place])] == 0 { place &+= 1 }
            guard place < end else { return nil }
            let b = bytes[place]
            if b == quote {
                index = place &+ 1
                return start ..< place
            }
            if b >= 128 {
                hasNonAscii = true
                place &+= 1
            } else if b == UInt8(ascii: "\"") || b == UInt8(ascii: "'") {
                place &+= 1
            } else if b == UInt8(ascii: "&") {
                guard validateReference(from: &place, limit: end) else { return nil }
            } else {
                return nil
            }
        }
        return nil
    }

    private mutating func validateReference(from place: inout Int, limit: Int) -> Bool {
        let stop = min(limit, place + 64)
        var close = place + 1
        while close < stop, bytes[close] != UInt8(ascii: ";") { close += 1 }
        guard close < stop else { return false }
        let name = bytes[(place + 1) ..< close]
        if Self.referenceScalar(name) == nil {
            guard knowsEntities, !name.isEmpty, Self.isValidName(name) else { return false }
            hasNonAscii = true
        }
        place = close + 1
        return true
    }

    private static func isValidName(_ name: SvgText) -> Bool {
        var i = name.startIndex
        guard i < name.endIndex, isName(name[i], isFirst: true) else { return false }
        i += 1
        while i < name.endIndex {
            guard isName(name[i], isFirst: false) else { return false }
            i += 1
        }
        return true
    }

    private mutating func declaration(_ visit: (Event) -> Bool) -> Bool {
        if starts("!--".utf8, at: index) {
            index += 3
            guard let comment = skip(past: "--"), byte(index) == UInt8(ascii: ">") else { return false }
            index += 1
            return isPlain(comment)
        }
        if starts("![CDATA[".utf8, at: index) {
            index += 8
            guard !open.isEmpty, let text = skip(past: "]]>") else { return false }
            return isPlain(text) && visit(.text(text.startIndex ..< text.endIndex, isEscaped: false))
        }
        guard starts("!DOCTYPE".utf8, at: index), !hasRoot, !hasDoctype else { return false }
        hasDoctype = true
        index += 8
        guard space(), !name().isEmpty else { return false }
        if space() {
            let literals = starts("SYSTEM".utf8, at: index) ? 1 : starts("PUBLIC".utf8, at: index) ? 2 : 0
            if literals > 0 {
                knowsEntities = true
                index += 6
                for _ in 0 ..< literals { guard space(), quoted() != nil else { return false } }
                space()
            }
        }
        if byte(index) == UInt8(ascii: "[") {
            knowsEntities = true
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "]") {
                if bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") { guard quoted() != nil else { return false } } else { index += 1 }
            }
            index += 1
            space()
        }
        index += 1
        return index <= bytes.count && bytes[index - 1] == UInt8(ascii: ">")
    }

    private static func isDeclaration(_ content: SvgText) -> Bool {
        var reader = SvgMarkup(Array(content), start: 0), values: [String: String] = [:], order: [String] = []
        while true {
            let hasSpace = reader.space()
            guard reader.index < reader.bytes.count else { break }
            let name = String(decoding: reader.bytes[reader.name()], as: UTF8.self)
            guard hasSpace, let value = reader.value() else { return false }
            values[name] = String(decoding: value, as: UTF8.self)
            order.append(name)
        }
        guard let version = values["version"]?.utf8, version.starts(with: "1.".utf8), version.dropFirst(2).allSatisfy(svgIsDigit), version.count > 2,
              order == ["version", "encoding", "standalone"].filter({ values[$0] != nil }), ["yes", "no", nil].contains(values["standalone"]) else { return false }
        guard let encoding = values["encoding"]?.utf8 else { return true }
        return encoding.first.map { isName($0, isFirst: true) && $0 < 128 && $0 != UInt8(ascii: "_") && $0 != UInt8(ascii: ":") } == true
            && encoding.allSatisfy { isName($0, isFirst: false) && $0 < 128 && $0 != UInt8(ascii: ":") }
    }

    private mutating func value() -> SvgText? {
        space()
        guard byte(index) == UInt8(ascii: "=") else { return nil }
        index += 1
        space()
        return quoted()
    }

    private mutating func quoted() -> SvgText? {
        let quote = byte(index)
        guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'"), let end = bytes[(index + 1)...].firstIndex(of: quote) else { return nil }
        defer { index = end + 1 }
        return bytes[(index + 1) ..< end]
    }

    private mutating func skip(past mark: String) -> SvgText? {
        let utf8 = mark.utf8, start = index, end = bytes.count
        guard let first = utf8.first else { return bytes[start ..< start] }
        while index < end {
            if bytes[index] == first, starts(utf8, at: index) {
                defer { index += utf8.count }
                return bytes[start ..< index]
            }
            index += 1
        }
        return nil
    }

    @discardableResult
    private mutating func space() -> Bool {
        let start = index, end = bytes.count
        while index < end, Self.isSpace(bytes[index]) { index &+= 1 }
        return index > start
    }

    private mutating func name() -> Range<Int> {
        let start = index, end = bytes.count
        guard index < end else { return start ..< start }
        let first = bytes[index]
        guard Self.isName(first, isFirst: true) else { return start ..< start }
        if first >= 128 { hasNonAscii = true }
        index &+= 1
        while index < end {
            let b = bytes[index]
            guard Self.isName(b, isFirst: false) else { break }
            if b >= 128 { hasNonAscii = true }
            index &+= 1
        }
        return start ..< index
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

    private static func isName(_ byte: UInt8, isFirst: Bool) -> Bool {
        byte >= 128 || (byte | 32 >= UInt8(ascii: "a") && byte | 32 <= UInt8(ascii: "z")) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: ":")
            || !isFirst && (svgIsDigit(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "."))
    }

    private func isPlain(_ text: SvgText) -> Bool { text.allSatisfy { $0 >= 32 || Self.isSpace($0) } }
}
