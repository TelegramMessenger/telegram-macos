enum HighlightEscapes {
    private struct Member {
        let text: ArraySlice<UInt8>
        let low: Int?
        let high: Int?
    }

    private struct Members {
        var end = 0
        var isInverted = false
        var list: [Member] = []

        var isWide: Bool { list.contains { ($0.low ?? 0) > 127 || ($0.high ?? 0) > 127 } }

        func isRange(_ low: Int, _ high: Int) -> Bool { list.count == 1 && list[0].low == low && list[0].high == high }
    }

    static func widened(_ pattern: [UInt8]) -> [UInt8] {
        guard zip(pattern, pattern.dropFirst()).contains(where: { $0 == UInt8(ascii: "\\") && $1 == UInt8(ascii: "u") }) else { return pattern }
        var result: [UInt8] = [], position = 0
        result.reserveCapacity(pattern.count)
        while position < pattern.count {
            if pattern[position] == UInt8(ascii: "\\") {
                if let (scalar, length) = scalar(pattern, position) {
                    result += scalar > 127 ? Array("(?:".utf8) + encoded(scalar) + Array(")".utf8) : encoded(scalar)
                    position += length
                } else {
                    result += pattern[position ..< min(position + 2, pattern.count)]
                    position += 2
                }
            } else if pattern[position] == UInt8(ascii: "["), let (text, end) = pair(pattern, position) ?? wide(pattern, position) {
                result += text
                position = end
            } else {
                result.append(pattern[position])
                position += 1
            }
        }
        return result
    }

    static func digit(_ byte: UInt8) -> Int? {
        switch byte {
        case 48 ... 57: return Int(byte) - 48
        case 65 ... 70: return Int(byte) - 55
        case 97 ... 102: return Int(byte) - 87
        default: return nil
        }
    }

    private static func unit(_ pattern: [UInt8], _ start: Int) -> Int? {
        guard start + 6 <= pattern.count, pattern[start] == UInt8(ascii: "\\"), pattern[start + 1] == UInt8(ascii: "u") else { return nil }
        return pattern[(start + 2) ..< (start + 6)].reduce(0) { value, byte in value.flatMap { value in digit(byte).map { value << 4 | $0 } } }
    }

    private static func scalar(_ pattern: [UInt8], _ start: Int) -> (Int, Int)? {
        guard let value = unit(pattern, start) else { return nil }
        if (0xd800 ... 0xdbff).contains(value), let low = unit(pattern, start + 6), (0xdc00 ... 0xdfff).contains(low) {
            return (0x10000 + (value - 0xd800) << 10 + low - 0xdc00, 12)
        }
        return (value, 6)
    }

    private static func encoded(_ scalar: Int) -> [UInt8] {
        func byte(_ value: Int) -> [UInt8] {
            let digits = Array("0123456789ABCDEF".utf8)
            return [UInt8(ascii: "\\"), UInt8(ascii: "x"), digits[value >> 4], digits[value & 15]]
        }
        func tail(_ shift: Int) -> [UInt8] { byte(0x80 | scalar >> shift & 0x3f) }
        if scalar < 0x80 { return byte(scalar) }
        if scalar < 0x800 { return byte(0xc0 | scalar >> 6) + tail(0) }
        if scalar < 0x10000 { return byte(0xe0 | scalar >> 12) + tail(6) + tail(0) }
        return byte(0xf0 | scalar >> 18) + tail(12) + tail(6) + tail(0)
    }

    private static func members(_ pattern: [UInt8], _ start: Int) -> Members? {
        var result = Members(), position = start + 1
        if position < pattern.count, pattern[position] == UInt8(ascii: "^") {
            result.isInverted = true
            position += 1
        }
        func piece(_ start: Int) -> (Int?, Int) {
            if let (scalar, length) = scalar(pattern, start) { return (scalar, length) }
            return (nil, pattern[start] == UInt8(ascii: "\\") && start + 1 < pattern.count ? 2 : 1)
        }
        while position < pattern.count, pattern[position] != UInt8(ascii: "]") {
            let (low, length) = piece(position)
            var end = position + length, high: Int?
            if end + 1 < pattern.count, pattern[end] == UInt8(ascii: "-"), pattern[end + 1] != UInt8(ascii: "]") {
                let (last, length) = piece(end + 1)
                (high, end) = (last, end + 1 + length)
            }
            result.list.append(Member(text: pattern[position ..< end], low: low, high: high))
            position = end
        }
        guard position < pattern.count else { return nil }
        result.end = position + 1
        return result
    }

    private static func pair(_ pattern: [UInt8], _ start: Int) -> ([UInt8], Int)? {
        guard let lead = members(pattern, start), !lead.isInverted else { return nil }
        var end = lead.end
        if lead.isRange(0xd800, 0xdbff) {
            guard end < pattern.count, let trail = members(pattern, end), !trail.isInverted, trail.isRange(0xdc00, 0xdfff) else { return nil }
            end = trail.end
        } else if lead.isRange(0xd800, 0xdfff), pattern[end...].starts(with: "{2}".utf8) {
            end += 3
        } else {
            return nil
        }
        return (Array("(?:[\\xF0-\\xF4][\\x80-\\xBF]{3})".utf8), end)
    }

    private static func wide(_ pattern: [UInt8], _ start: Int) -> ([UInt8], Int)? {
        guard let members = members(pattern, start), members.isWide else { return nil }
        var narrow: [UInt8] = [], choices: [[UInt8]] = []
        for member in members.list {
            if (member.low ?? 0) <= 127, (member.high ?? 0) <= 127 {
                narrow += member.text
            } else if member.high == nil, let low = member.low {
                choices.append(encoded(low))
            } else if !members.isInverted {
                return nil
            }
        }
        if choices.isEmpty { return (Array("[^".utf8) + narrow + Array("]".utf8), members.end) }
        if !narrow.isEmpty { choices.insert(Array((narrow[0] == UInt8(ascii: "^") ? "[\\" : "[").utf8) + narrow + Array("]".utf8), at: 0) }
        let text = Array(choices.joined(separator: Array("|".utf8)))
        return (Array((members.isInverted ? "(?:(?!" : "(?:").utf8) + text + Array((members.isInverted ? ")[\\s\\S])" : ")").utf8), members.end)
    }
}
