public enum HexColorLiteral {
    public static func rgba(_ literal: String) -> UInt32? {
        guard (7...9).contains(literal.utf8.count), literal.utf8.allSatisfy({ $0 == UInt8(ascii: "#") || nibble($0) != nil }) else { return nil }
        let chars = Array(literal.utf8)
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
