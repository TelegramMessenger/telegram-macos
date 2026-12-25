enum DocumentMarkdownAutolinks {
    private static let trustedDots = 10

    static func bracketed(_ bytes: [UInt8], at open: Int) -> (text: Range<Int>, isMail: Bool)? {
        var index = open + 1
        guard let first = bytes.byte(index), first.isMarkdownAlphanumeric || isMailName(first) else { return nil }
        while index < bytes.count, bytes[index].isMarkdownAlphanumeric || isMailName(bytes[index]) { index += 1 }
        if bytes.byte(index) == UInt8(ascii: ":"), first.isMarkdownLetter, (3 ... 33).contains(index - open),
           bytes[open + 1 ..< index].allSatisfy({ $0.isMarkdownAlphanumeric || "+-.".utf8.contains($0) }) {
            while index < bytes.count, bytes[index] > 0x20, bytes[index] != UInt8(ascii: "<"), bytes[index] != UInt8(ascii: ">") { index += 1 }
            return bytes.byte(index) == UInt8(ascii: ">") ? (open + 1 ..< index, false) : nil
        }
        guard bytes.byte(index) == UInt8(ascii: "@") else { return nil }
        var label = 0
        repeat {
            let start = index + 1
            index = start
            while index < bytes.count, bytes[index].isMarkdownAlphanumeric || bytes[index] == UInt8(ascii: "-") { index += 1 }
            label = index - start
            guard (1 ... 63).contains(label), bytes[start] != UInt8(ascii: "-"), bytes[index - 1] != UInt8(ascii: "-") else { return nil }
        } while bytes.byte(index) == UInt8(ascii: ".")
        return bytes.byte(index) == UInt8(ascii: ">") ? (open + 1 ..< index, true) : nil
    }

    private static func isMailName(_ byte: UInt8) -> Bool { ".!#$%&'*+/=?^_`{|}~-".utf8.contains(byte) }

    static func web(_ bytes: [UInt8], at start: Int, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        guard start + 3 < bytes.count, bytes[start] == 0x77, bytes[start + 1] == 0x77, bytes[start + 2] == 0x77, bytes[start + 3] == 0x2e else { return nil }
        if start > 0 {
            let prev = bytes[start - 1]
            guard prev.isMarkdownSpace || prev == 0x2a || prev == 0x5f || prev == 0x7e || prev == 0x28 else { return nil }
        }
        return try end(bytes, from: start, text: start, needsDot: true, &budget)
    }

    static func address(_ bytes: [UInt8], colon: Int, _ budget: inout DocumentMarkdownBudget) throws -> (start: Int, end: Int)? {
        guard colon + 2 < bytes.count, bytes[colon] == 0x3a, bytes[colon + 1] == 0x2f, bytes[colon + 2] == 0x2f else { return nil }
        var start = colon
        while start > 0, colon - start < 6, bytes[start - 1].isMarkdownLetter { start -= 1 }
        let len = colon - start
        let isScheme: Bool
        if len == 4 {
            isScheme = (bytes[start] | 0x20) == 0x68 && (bytes[start + 1] | 0x20) == 0x74 && (bytes[start + 2] | 0x20) == 0x74 && (bytes[start + 3] | 0x20) == 0x70
        } else if len == 5 {
            isScheme = (bytes[start] | 0x20) == 0x68 && (bytes[start + 1] | 0x20) == 0x74 && (bytes[start + 2] | 0x20) == 0x74 && (bytes[start + 3] | 0x20) == 0x70 && (bytes[start + 4] | 0x20) == 0x73
        } else if len == 3 {
            isScheme = (bytes[start] | 0x20) == 0x66 && (bytes[start + 1] | 0x20) == 0x74 && (bytes[start + 2] | 0x20) == 0x70
        } else {
            isScheme = false
        }
        guard isScheme else { return nil }
        let host = colon + 3
        guard host < bytes.count, isHost(bytes.scalar(at: host)) else { return nil }
        return try end(bytes, from: host, text: start, needsDot: false, &budget).map { (start, $0) }
    }

    private static func isHost(_ scalar: Unicode.Scalar) -> Bool { !scalar.isMarkdownSpace && !scalar.isMarkdownPunctuation }

    private static func end(_ bytes: [UInt8], from host: Int, text start: Int, needsDot: Bool, _ budget: inout DocumentMarkdownBudget) throws -> Int? {
        guard let dots = dots(bytes, from: host), dots > 0 || !needsDot else { return nil }
        let end = bytes[host...].firstIndex { $0.isMarkdownSpace || $0 == UInt8(ascii: "<") } ?? bytes.count
        try budget.spend(end - start)
        let trimmed = trimmed(bytes, start ..< end)
        return trimmed > start ? trimmed : nil
    }

    private static func dots(_ bytes: [UInt8], from host: Int) -> Int? {
        var index = host + 1, dots = 0, hasUnderscore = false, hadUnderscore = false
        while index < bytes.count - 1, dots <= trustedDots {
            if bytes[index] == UInt8(ascii: "\\"), index < bytes.count - 2 { index += 1 }
            let byte = bytes[index]
            if byte == UInt8(ascii: "_") {
                hasUnderscore = true
            } else if byte == UInt8(ascii: ".") {
                (hadUnderscore, hasUnderscore) = (hasUnderscore, false)
                dots += 1
            } else if byte >= 0x80 || byte != UInt8(ascii: "-") && !isHost(Unicode.Scalar(byte)) {
                break
            }
            index += 1
        }
        return dots > trustedDots || !hadUnderscore && !hasUnderscore ? dots : nil
    }

    static func trimmed(_ bytes: [UInt8], _ range: Range<Int>) -> Int {
        var end = range.upperBound
        var unopened = bytes[range].reduce(0) { $0 + ($1 == UInt8(ascii: ")") ? 1 : $1 == UInt8(ascii: "(") ? -1 : 0) }
        while end > range.lowerBound {
            let last = bytes[end - 1]
            if last == UInt8(ascii: ")") {
                guard unopened > 0 else { return end }
                unopened -= 1
            } else if last == UInt8(ascii: ";") {
                var name = end - 1
                while name > range.lowerBound, bytes[name - 1].isMarkdownLetter { name -= 1 }
                if name < end - 1, name > range.lowerBound, bytes[name - 1] == UInt8(ascii: "&") { end = name }
            } else if !Self.trailingPunctuation[Int(last)] {
                return end
            }
            end -= 1
        }
        return end
    }

    private static let trailingPunctuation: [Bool] = (0 ..< 256).map { "?!.,:*_~'\"".utf8.contains(UInt8($0)) }

    static func mail(_ text: [UInt8], after start: Int) -> (range: Range<Int>, hasScheme: Bool)? {
        var searched = start, hasScheme = false, hasPath = false, hasDot = false
        while let at = text[searched...].firstIndex(of: UInt8(ascii: "@")) {
            searched = at + 1
            var name = at
            while name > start {
                if text[name - 1] == UInt8(ascii: ":"), let scheme = scheme(text, before: name, after: start) {
                    hasScheme = true
                    hasPath = hasPath || scheme == "xmpp:"
                } else if !text[name - 1].isMarkdownAlphanumeric, !".+-_".utf8.contains(text[name - 1]) {
                    break
                }
                name -= 1
            }
            guard name < at else { continue }
            var end = at + 1
            while end < text.count {
                if text[end] == UInt8(ascii: "."), end + 1 < text.count, text[end + 1].isMarkdownAlphanumeric {
                    hasDot = true
                } else if !text[end].isMarkdownAlphanumeric, text[end] != UInt8(ascii: "-"), text[end] != UInt8(ascii: "_"), !hasPath || text[end] != UInt8(ascii: "/") {
                    break
                }
                end += 1
            }
            guard text.byte(end) != UInt8(ascii: "@") else { continue }
            guard hasDot, text[end - 1].isMarkdownLetter else {
                (hasScheme, hasPath, hasDot) = (false, false, false)
                continue
            }
            return (name ..< trimmed(text, name ..< end), hasScheme)
        }
        return nil
    }

    private static func scheme(_ text: [UInt8], before end: Int, after start: Int) -> String? {
        ["mailto:", "xmpp:"].first {
            let first = end - $0.utf8.count
            return first >= start && text.starts(with: $0, at: first) && text.byte(first - 1)?.isMarkdownAlphanumeric != true
        }
    }
}
