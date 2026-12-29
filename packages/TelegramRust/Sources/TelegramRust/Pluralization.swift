import Foundation

public enum PluralizationForm: UInt8 {
    case zero, one, two, few, many, other
    public var name: String { Self.names[Int(rawValue)] }
    private static let names = ["zero", "one", "two", "few", "many", "other"]
}

public func numberPluralizationForm(_ hash: UInt32, _ number: Int32) -> PluralizationForm {
    let input = UInt64(hash) << 32 | UInt64(UInt32(bitPattern: number))
    var result = PluralizationForm.other.rawValue
    _ = telegram_plural_form(input, "", 0, &result, 1)
    return PluralizationForm(rawValue: result) ?? .other
}

public func languageCodehash(_ code: String?) -> UInt32 {
    guard var code, !code.isEmpty else { return 0 }
    var options: UInt64 = 0
    if code.prefix(2).lowercased() == "pt", let region = Locale(identifier: code).regionCode, region.utf8.count == 2 {
        options = region.utf8.reduce(0) { $0 << 8 | UInt64($1) }
    }
    // Only Swift can distinguish a separator Character from part of a grapheme cluster.
    if !code.utf8.allSatisfy({ $0 < 128 }), let end = code.firstIndex(of: "_") ?? (code.hasSuffix("-raw") ? code.firstIndex(of: "-") : nil) {
        code = String(code[..<end])
        options |= 1 << 16
    }
    var hash: UInt32 = 0
    _ = telegram_language_code_hash(options, code, code.utf8.count, &hash, 4)
    return UInt32(littleEndian: hash)
}
