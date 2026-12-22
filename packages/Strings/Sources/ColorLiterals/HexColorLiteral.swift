public enum HexColorLiteral {
    public static func components(_ literal: String) -> (rgb: UInt32, alpha: Double)? {
        if literal.utf8.count == 12 {
            let parts = literal.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].first == "#", parts[0].utf8.count == 7,
                  parts[0].dropFirst().allSatisfy(\.isHexDigit), let rgb = UInt32(parts[0].dropFirst(), radix: 16),
                  parts[1] == "1.00" || parts[1].hasPrefix("0."), let alpha = Double(parts[1]) else { return nil }
            return (rgb, alpha)
        }
        guard let value = rgba(literal) else { return nil }
        return (value >> 8, Double(value & 0xff) / 255)
    }

    public static func rgba(_ literal: String) -> UInt32? {
        let chars = Array(literal.utf8)
        guard (7...9).contains(chars.count), chars.allSatisfy({ $0 == UInt8(ascii: "#") || nibble($0) != nil }) else { return nil }
        guard let rgb = scan(chars[(chars[0] == UInt8(ascii: "#") ? 1 : 0)..<7]) else { return nil }
        let alpha = chars.count == 9 ? scan(chars[7...]) ?? 0 : 0xff
        return rgb << 8 | alpha
    }

    private static func scan(_ chars: ArraySlice<UInt8>) -> UInt32? {
        let digits = chars.prefix { nibble($0) != nil }
        return digits.isEmpty ? nil : digits.reduce(0) { $0 << 4 | nibble($1)! }
    }

    private static func nibble(_ char: UInt8) -> UInt32? {
        Character(Unicode.Scalar(char)).hexDigitValue.map(UInt32.init)
    }
}
