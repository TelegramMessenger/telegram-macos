struct SvgMarkup {
    typealias Attributes = [(name: SvgText, value: SvgText)]

    enum Event {
        case start(SvgText, Attributes), end(SvgText), text(SvgText, isEscaped: Bool)
    }

    private static let depth = 256

    private let bytes: SvgText
    private var index: Int
    private var open: [SvgText] = []
    private var hasRoot = false, hasDoctype = false, knowsEntities = false

    private init(_ bytes: SvgText) { (self.bytes, index) = (bytes, bytes.startIndex) }

    static func read(_ bytes: [UInt8], _ visit: (Event) -> Bool) -> Bool {
        let isMarked = bytes.starts(with: [0xEF, 0xBB, 0xBF])
        var reader = SvgMarkup(bytes[(isMarked ? 3 : 0)...])
        return reader.read(visit)
    }

    static func decoded(_ text: SvgText, isEscaped: Bool = true) -> [UInt8] {
        var result: [UInt8] = [], index = text.startIndex
        while index < text.endIndex {
            if text[index] == 13 {
                result.append(10)
                index += text.byte(index + 1) == 10 ? 2 : 1
            } else if isEscaped, text[index] == UInt8(ascii: "&"), let end = text[index...].firstIndex(of: UInt8(ascii: ";")), let value = reference(text[(index + 1) ..< end]) {
                result += value
                index = end + 1
            } else {
                result.append(text[index])
                index += 1
            }
        }
        return result
    }

    private static func reference(_ name: SvgText) -> [UInt8]? {
        if name.first == UInt8(ascii: "#") {
            let isHex = name.byte(name.startIndex + 1) == UInt8(ascii: "x"), digits = String(decoding: name.dropFirst(isHex ? 2 : 1), as: UTF8.self)
            guard digits.first != "+", let code = UInt32(digits, radix: isHex ? 16 : 10), let scalar = Unicode.Scalar(code), code == 9 || code == 10 || code == 13 || code >= 32, code != 0xFFFE, code != 0xFFFF else { return nil }
            return Array(String(scalar).utf8)
        }
        switch String(decoding: name.prefix(5), as: UTF8.self) {
        case "amp": return [UInt8(ascii: "&")]
        case "lt": return [UInt8(ascii: "<")]
        case "gt": return [UInt8(ascii: ">")]
        case "quot": return [UInt8(ascii: "\"")]
        case "apos": return [UInt8(ascii: "'")]
        default: return nil
        }
    }

    private mutating func read(_ visit: (Event) -> Bool) -> Bool {
        while index < bytes.endIndex {
            guard bytes[index] == UInt8(ascii: "<") else {
                let start = index
                index = bytes[index...].firstIndex(of: UInt8(ascii: "<")) ?? bytes.endIndex
                let text = bytes[start ..< index]
                guard open.isEmpty ? text.allSatisfy(Self.isSpace) : !text.contains("]]>") && isReadable(text) && visit(.text(text, isEscaped: true)) else { return false }
                continue
            }
            index += 1
            switch bytes.byte(index) {
            case UInt8(ascii: "?"):
                let isFirst = index == bytes.startIndex + 1
                index += 1
                let target = name()
                guard !target.isEmpty, Self.isSpace(bytes.byte(index)) || bytes.starts(Array("?>".utf8), at: index), let content = skip(past: "?>"), isPlain(content) else { return false }
                if String(decoding: target.prefix(4), as: UTF8.self).lowercased() == "xml" {
                    guard isFirst, target.elementsEqual("xml".utf8), Self.isDeclaration(content) else { return false }
                }
            case UInt8(ascii: "!"):
                guard declaration(visit) else { return false }
            case UInt8(ascii: "/"):
                index += 1
                let name = name()
                space()
                guard bytes.byte(index) == UInt8(ascii: ">"), open.last == name, visit(.end(name)) else { return false }
                open.removeLast()
                index += 1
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
        var attributes: Attributes = [], names = Set<SvgText>()
        while index < bytes.endIndex {
            let hasSpace = space(), byte = bytes.byte(index)
            if byte == UInt8(ascii: ">") || byte == UInt8(ascii: "/") {
                index += byte == UInt8(ascii: "/") ? 2 : 1
                guard index <= bytes.endIndex, bytes[index - 1] == UInt8(ascii: ">"), visit(.start(name, attributes)) else { return false }
                if byte == UInt8(ascii: "/") { return visit(.end(name)) }
                open.append(name)
                return true
            }
            let attribute = self.name()
            guard hasSpace, !attribute.isEmpty, let value = value(), names.insert(attribute).inserted, !value.contains(UInt8(ascii: "<")), isReadable(value) else { return false }
            attributes.append((attribute, value))
        }
        return false
    }

    private mutating func declaration(_ visit: (Event) -> Bool) -> Bool {
        if bytes.starts(Array("!--".utf8), at: index) {
            index += 3
            guard let comment = skip(past: "--"), bytes.byte(index) == UInt8(ascii: ">") else { return false }
            index += 1
            return isPlain(comment)
        }
        if bytes.starts(Array("![CDATA[".utf8), at: index) {
            index += 8
            guard !open.isEmpty, let text = skip(past: "]]>") else { return false }
            return isPlain(text) && visit(.text(text, isEscaped: false))
        }
        guard bytes.starts(Array("!DOCTYPE".utf8), at: index), !hasRoot, !hasDoctype else { return false }
        hasDoctype = true
        index += 8
        guard space(), !name().isEmpty else { return false }
        if space(), let literals = [("SYSTEM", 1), ("PUBLIC", 2)].first(where: { bytes.starts(Array($0.0.utf8), at: index) })?.1 {
            knowsEntities = true
            index += 6
            for _ in 0 ..< literals { guard space(), quoted() != nil else { return false } }
            space()
        }
        if bytes.byte(index) == UInt8(ascii: "[") {
            knowsEntities = true
            index += 1
            while index < bytes.endIndex, bytes[index] != UInt8(ascii: "]") {
                if bytes[index] == UInt8(ascii: "\"") || bytes[index] == UInt8(ascii: "'") { guard quoted() != nil else { return false } } else { index += 1 }
            }
            index += 1
            space()
        }
        index += 1
        return index <= bytes.endIndex && bytes[index - 1] == UInt8(ascii: ">")
    }

    private static func isDeclaration(_ content: SvgText) -> Bool {
        var reader = SvgMarkup(content), values: [String: String] = [:], order: [String] = []
        while true {
            let hasSpace = reader.space()
            guard reader.index < content.endIndex else { break }
            let name = String(decoding: reader.name(), as: UTF8.self)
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
        guard bytes.byte(index) == UInt8(ascii: "=") else { return nil }
        index += 1
        space()
        return quoted()
    }

    private mutating func quoted() -> SvgText? {
        let quote = bytes.byte(index)
        guard quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'"), let end = bytes[(index + 1)...].firstIndex(of: quote) else { return nil }
        defer { index = end + 1 }
        return bytes[(index + 1) ..< end]
    }

    private mutating func skip(past mark: String) -> SvgText? {
        let mark = Array(mark.utf8), start = index
        while index < bytes.endIndex {
            if bytes.starts(mark, at: index) {
                defer { index += mark.count }
                return bytes[start ..< index]
            }
            index += 1
        }
        return nil
    }

    @discardableResult
    private mutating func space() -> Bool {
        let start = index
        while Self.isSpace(bytes.byte(index)) { index += 1 }
        return index > start
    }

    private mutating func name() -> SvgText {
        let start = index
        while index < bytes.endIndex, Self.isName(bytes[index], isFirst: index == start) { index += 1 }
        return bytes[start ..< index]
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 32 || byte == 9 || byte == 10 || byte == 13 }

    private static func isName(_ byte: UInt8, isFirst: Bool) -> Bool {
        byte >= 128 || (byte | 32 >= UInt8(ascii: "a") && byte | 32 <= UInt8(ascii: "z")) || byte == UInt8(ascii: "_") || byte == UInt8(ascii: ":")
            || !isFirst && (svgIsDigit(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "."))
    }

    private func isPlain(_ text: SvgText) -> Bool { text.allSatisfy { $0 >= 32 || Self.isSpace($0) } }

    private func isReadable(_ text: SvgText) -> Bool {
        guard isPlain(text) else { return false }
        var index = text.startIndex
        while let start = text[index...].firstIndex(of: UInt8(ascii: "&")) {
            guard let end = text[start...].prefix(64).firstIndex(of: UInt8(ascii: ";")) else { return false }
            let name = text[(start + 1) ..< end]
            guard Self.reference(name) != nil || knowsEntities && !name.isEmpty && name.indices.allSatisfy({ Self.isName(name[$0], isFirst: $0 == name.startIndex) }) else { return false }
            index = end + 1
        }
        return true
    }
}
