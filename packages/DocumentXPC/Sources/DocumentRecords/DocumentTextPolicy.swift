import Foundation

public enum DocumentTextPolicy {
    public static let maximumInputBytes = 2_097_152
    public static let maximumTextUnits = 400_000
    public static let maximumRuns = 20_000
    public static let linkSeparators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    public static func safeLink(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 8192 else { return nil }
        let first = value.utf8[value.utf8.startIndex]
        guard first == 0x68 || first == 0x48 || first == 0x74 || first == 0x54 else { return nil }
        if isSimpleASCIIWebLink(value.utf8) { return value }
        guard !value.unicodeScalars.contains(where: linkSeparators.contains),
              let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https", "tg"].contains(scheme) else { return nil }
        if scheme != "tg", url.host?.isEmpty != false { return nil }
        return value
    }

    public static func isSimpleASCIIWebLink<Bytes: Collection>(_ bytes: Bytes) -> Bool where Bytes.Element == UInt8 {
        var iterator = bytes.makeIterator()
        guard let b0 = iterator.next(), let b1 = iterator.next(), let b2 = iterator.next(), let b3 = iterator.next(), let b4 = iterator.next() else { return false }
        var length = 5
        if b0 == 0x68 && b1 == 0x74 && b2 == 0x74 && b3 == 0x70 {
            if b4 == 0x73 {
                guard iterator.next() == 0x3a, iterator.next() == 0x2f, iterator.next() == 0x2f else { return false }
                length = 8
            } else if b4 == 0x3a {
                guard iterator.next() == 0x2f, iterator.next() == 0x2f else { return false }
                length = 7
            } else {
                return false
            }
        } else if !(b0 == 0x74 && b1 == 0x67 && b2 == 0x3a && b3 == 0x2f && b4 == 0x2f) {
            return false
        }
        var hostLen = 0
        var hasLetter = false
        var prevDot = true
        var prevDash = false
        var tailFirst: UInt8?
        while let b = iterator.next() {
            length += 1
            if length > 8192 { return false }
            if b == 0x2f || b == 0x3f || b == 0x23 {
                tailFirst = b
                break
            }
            if b &- 0x61 < 26 {
                hasLetter = true
                prevDot = false
                prevDash = false
            } else if b &- 0x30 < 10 {
                prevDot = false
                prevDash = false
            } else if b == 0x2e {
                if prevDot || prevDash { return false }
                prevDot = true
                prevDash = false
            } else if b == 0x2d {
                if prevDot { return false }
                prevDot = false
                prevDash = true
            } else {
                return false
            }
            hostLen += 1
            if hostLen > 255 { return false }
        }
        guard hostLen > 0, hasLetter, !prevDot, !prevDash else { return false }
        var hasFragment = tailFirst == 0x23
        while let b = iterator.next() {
            length += 1
            if length > 8192 { return false }
            if b == 0x25 {
                guard let h1 = iterator.next(), let h2 = iterator.next(), isASCIIHex(h1), isASCIIHex(h2) else { return false }
                length += 2
                if length > 8192 { return false }
            } else if b == 0x23 {
                if hasFragment { return false }
                hasFragment = true
            } else if !safeURLTail[Int(b)] {
                return false
            }
        }
        return true
    }

    private static let safeURLTail: [Bool] = (0 ..< 256).map { code in
        let b = UInt8(code)
        return (b | 0x20) &- 0x61 < 26 || b &- 0x30 < 10 || "-._~!$&'()*+,;=:@/?".utf8.contains(b)
    }

    private static func isASCIIHex(_ b: UInt8) -> Bool {
        b &- 0x30 < 10 || (b | 0x20) &- 0x61 < 6
    }
}

extension DocumentAttributedText {
    public var isSanitized: Bool {
        isValid && text.utf16.count <= DocumentTextPolicy.maximumTextUnits && !text.contains("\u{fffc}") && runs.count <= DocumentTextPolicy.maximumRuns && runs.allSatisfy {
            $0.attachment == nil && ($0.link == nil || DocumentTextPolicy.safeLink($0.link) != nil)
        }
    }
}

struct DocumentUTF16 {
    let count: Int, units: [UInt16]
    private let hasSurrogate: Bool

    init?(_ text: String, maximum: Int, needsUnits: @autoclosure () -> Bool = false) {
        var count = 0, hasSurrogate = false
        for b in text.utf8 {
            if b < 0x80 { count += 1 }
            else if b >= 0xf0 { count += 2; hasSurrogate = true }
            else if b >= 0xc0 { count += 1 }
        }
        guard count <= maximum else { return nil }
        (self.count, self.hasSurrogate) = (count, hasSurrogate)
        units = hasSurrogate || needsUnits() ? Array(text.utf16) : []
    }

    func boundary(_ index: Int) -> Bool {
        !hasSurrogate || index == 0 || index == units.count || !(0xdc00 ... 0xdfff).contains(units[index]) || !(0xd800 ... 0xdbff).contains(units[index - 1])
    }
}
