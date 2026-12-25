enum DocumentMarkdownLinks {
    static let maximumLabel = 1000
    private static let maximumNesting = 32

    static func skipSpaces(_ bytes: [UInt8], from start: Int) -> Int {
        bytes[start...].firstIndex { !$0.isMarkdownSpace } ?? bytes.count
    }

    static func label(_ bytes: [UInt8], at open: Int) -> Range<Int>? {
        guard bytes.byte(open) == UInt8(ascii: "[") else { return nil }
        var index = open + 1
        while index < bytes.count, index - open <= maximumLabel + 1, bytes[index] != UInt8(ascii: "[") {
            if bytes[index] == UInt8(ascii: "]") { return open + 1 ..< index }
            index += bytes.markdownEscape(at: index) == nil ? 1 : 2
        }
        return nil
    }

    static func destination(_ bytes: [UInt8], at start: Int, _ budget: inout DocumentMarkdownBudget) -> (text: Range<Int>, end: Int)? {
        var index = start
        defer { budget.add(index - start) }
        if bytes.byte(start) == UInt8(ascii: "<") {
            index += 1
            while index < bytes.count, bytes[index] != UInt8(ascii: "<"), bytes[index] != 0x0a {
                if bytes[index] == UInt8(ascii: ">") { return (bytes.markdownTrimmed(start + 1 ..< index), index + 1) }
                index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
            }
            return nil
        }
        var depth = 0
        while index < bytes.count, !bytes[index].isMarkdownSpace {
            if bytes[index] == UInt8(ascii: "(") {
                depth += 1
                guard depth <= maximumNesting else { return nil }
            } else if bytes[index] == UInt8(ascii: ")") {
                guard depth > 0 else { break }
                depth -= 1
            }
            index += bytes.markdownEscape(at: index) == nil ? 1 : 2
        }
        return (start ..< index, index)
    }

    static func title(_ bytes: [UInt8], at start: Int, _ budget: inout DocumentMarkdownBudget) -> (text: Range<Int>, end: Int)? {
        guard let open = bytes.byte(start), open == UInt8(ascii: "\"") || open == UInt8(ascii: "'") || open == UInt8(ascii: "(") else { return nil }
        let close = open == UInt8(ascii: "(") ? UInt8(ascii: ")") : open
        var index = start + 1, last: Int?
        defer { budget.add(index - start) }
        while index < bytes.count {
            let isEscaped = index > start + 1 && bytes[index - 1] == UInt8(ascii: "\\")
            if bytes[index] == close { last = index }
            if !isEscaped, bytes[index] == close || bytes[index] == open { break }
            index += 1
        }
        return last.map { (start + 1 ..< $0, $0 + 1) }
    }

    static func inline(_ bytes: [UInt8], at open: Int, _ budget: inout DocumentMarkdownBudget) -> (destination: [UInt8], title: [UInt8], end: Int)? {
        guard bytes.byte(open) == UInt8(ascii: "("), let destination = destination(bytes, at: skipSpaces(bytes, from: open + 1), &budget) else { return nil }
        var end = skipSpaces(bytes, from: destination.end)
        var title = 0 ..< 0
        if end > destination.end, let found = self.title(bytes, at: end, &budget) {
            title = found.text
            end = skipSpaces(bytes, from: found.end)
        }
        guard bytes.byte(end) == UInt8(ascii: ")") else { return nil }
        return (bytes.markdownUnescaped(destination.text), bytes.markdownUnescaped(title), end + 1)
    }

    static func encoded(_ written: [UInt8]) -> String {
        var isASCII = true
        for byte in written where byte >= 0x80 {
            isASCII = false
            break
        }
        let destination = isASCII ? written : Array(String(decoding: written, as: UTF8.self).unicodeScalars.lazy.filter { !$0.properties.isBidiControl }.flatMap { String($0).utf8 })
        let count = destination.count
        var scheme = 0
        while scheme < count {
            let b = destination[scheme]
            if b == 0x3a || b == 0x2f || b == 0x3f || b == 0x23 { break }
            scheme += 1
        }
        let host: Int
        if scheme + 2 < count, destination[scheme] == 0x3a, destination[scheme + 1] == 0x2f, destination[scheme + 2] == 0x2f {
            host = scheme + 3
        } else if count >= 2, destination[0] == 0x2f, destination[1] == 0x2f {
            host = 2
        } else {
            host = 0
        }
        var path = 0
        if host > 0 {
            path = host
            while path < count {
                let b = destination[path]
                if b == 0x2f || b == 0x3f || b == 0x23 { break }
                path += 1
            }
        }
        var hasFragment = false
        var firstEncode = count
        var index = path
        while index < count {
            let byte = destination[index]
            let isEscape = byte == 0x25 && index + 2 < count && isHex(destination[index + 1]) && isHex(destination[index + 2])
            let startsFragment = byte == 0x23 && !hasFragment
            if !(allowedURLByte[Int(byte)] || isEscape || startsFragment) {
                firstEncode = index
                break
            }
            hasFragment = hasFragment || startsFragment
            index += 1
        }
        if firstEncode == count { return String(decoding: destination, as: UTF8.self) }
        var result = Array(destination[..<firstEncode])
        result.reserveCapacity(count + 16)
        for i in firstEncode ..< count {
            let byte = destination[i]
            let isEscape = byte == 0x25 && i + 2 < count && isHex(destination[i + 1]) && isHex(destination[i + 2])
            let startsFragment = byte == 0x23 && !hasFragment
            if allowedURLByte[Int(byte)] || isEscape || startsFragment {
                result.append(byte)
            } else {
                result.append(0x25)
                result.append(hexDigits[Int(byte >> 4)])
                result.append(hexDigits[Int(byte & 15)])
            }
            hasFragment = hasFragment || startsFragment
        }
        return String(decoding: result, as: UTF8.self)
    }

    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    private static let allowedURLByte: [Bool] = (0 ..< 256).map { code in
        let byte = UInt8(code)
        return byte.isMarkdownAlphanumeric || "-._~!$&'()*+,;=:@/?".utf8.contains(byte)
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        byte &- 0x30 < 10 || (byte | 0x20) &- 0x61 < 6
    }
}

struct DocumentMarkdownReferences {
    typealias Target = (destination: [UInt8], title: [UInt8])
    private static let minimumLimit = 100_000

    private let limit: Int
    private var used = 0
    private var targets: [String: Target] = [:]
    private var attributes: Set<String> = []

    init(limit: Int) {
        self.limit = max(limit, Self.minimumLimit)
    }

    mutating func target(_ label: ArraySlice<UInt8>) -> Target? {
        guard let target = targets[Self.key(label)] else { return nil }
        used += target.destination.count + target.title.count
        return used <= limit ? target : nil
    }

    func hasAttribute(_ label: ArraySlice<UInt8>) -> Bool { !attributes.isEmpty && attributes.contains(Self.key(label)) }

    static func key(_ label: ArraySlice<UInt8>) -> String {
        let words = label.split(whereSeparator: \.isMarkdownSpace).joined(separator: [0x20])
        return String(decoding: Array(words), as: UTF8.self).lowercased().uppercased().lowercased()
    }

    mutating func take(from content: inout [UInt8], _ budget: inout DocumentMarkdownBudget) throws {
        var start = 0
        while let end = take(content, at: start, &budget) {
            try budget.spend(end - start)
            start = end
        }
        if start > 0 { content.removeFirst(start) }
    }

    private mutating func take(_ bytes: [UInt8], at start: Int, _ budget: inout DocumentMarkdownBudget) -> Int? {
        if bytes.byte(start) == UInt8(ascii: "^") { return takeAttribute(bytes, at: start) }
        guard let label = DocumentMarkdownLinks.label(bytes, at: start), bytes.byte(label.upperBound + 1) == UInt8(ascii: ":") else { return nil }
        let from = DocumentMarkdownLinks.skipSpaces(bytes, from: label.upperBound + 2)
        guard let destination = DocumentMarkdownLinks.destination(bytes, at: from, &budget), destination.end > from else { return nil }
        var end = Self.lineEnd(bytes, from: destination.end), title: Range<Int>?
        let next = DocumentMarkdownLinks.skipSpaces(bytes, from: destination.end)
        if next > destination.end, let found = DocumentMarkdownLinks.title(bytes, at: next, &budget) {
            title = found.text
            end = Self.lineEnd(bytes, from: found.end) ?? end
        }
        guard let end else { return nil }
        let key = Self.key(bytes[label])
        guard !key.isEmpty else { return nil }
        if targets[key] == nil { targets[key] = (bytes.markdownUnescaped(destination.text), title.map(bytes.markdownUnescaped) ?? []) }
        return end
    }

    private mutating func takeAttribute(_ bytes: [UInt8], at start: Int) -> Int? {
        guard let label = DocumentMarkdownLinks.label(bytes, at: start + 1), bytes.byte(label.upperBound + 1) == UInt8(ascii: ":") else { return nil }
        let key = Self.key(bytes[label])
        let value = DocumentMarkdownLinks.skipSpaces(bytes, from: label.upperBound + 2)
        guard !key.isEmpty, value < bytes.count else { return nil }
        attributes.insert(key)
        return bytes[value...].firstIndex(of: 0x0a).map { $0 + 1 } ?? bytes.count
    }

    private static func lineEnd(_ bytes: [UInt8], from index: Int) -> Int? {
        let end = bytes[index...].firstIndex { !$0.isMarkdownBlank } ?? bytes.count
        return end == bytes.count ? end : bytes[end] == 0x0a ? end + 1 : nil
    }
}
