import Foundation
import TelegramRust

public enum DocumentTextPolicy {
    public static let maximumInputBytes = 2_097_152
    public static let maximumTextUnits = 400_000
    public static let maximumRuns = 20_000
    public static let linkSeparators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    public static func safeLink(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        let bytes = Array(value.utf8)
        var none: [UInt8] = []
        return telegram_document_records_safe_link(0, bytes, bytes.count, &none, 0) == TELEGRAM_RUST_DONE ? value : nil
    }

    public static func isSimpleASCIIWebLink<Bytes: Collection>(_ bytes: Bytes) -> Bool where Bytes.Element == UInt8 {
        let raw = Array(bytes)
        var none: [UInt8] = []
        return telegram_document_records_plain_link(0, raw, raw.count, &none, 0) == TELEGRAM_RUST_DONE
    }
}

extension DocumentAttributedText {
    public var isSanitized: Bool {
        isValid && text.utf16.count <= DocumentTextPolicy.maximumTextUnits && (!text.utf8.contains(0xef) || !text.contains("\u{fffc}")) && runs.count <= DocumentTextPolicy.maximumRuns && runs.allSatisfy {
            $0.attachment == nil && ($0.link == nil || DocumentTextPolicy.safeLink($0.link) != nil)
        }
    }
}

struct DocumentUTF16 {
    let count: Int, units: [UInt16]
    private let hasSurrogate: Bool

    init?(_ text: String, maximum: Int, needsUnits: @autoclosure () -> Bool = false) {
        if text.utf8.count == text.utf16.count {
            guard text.utf8.count <= maximum else { return nil }
            count = text.utf8.count
            hasSurrogate = false
            units = needsUnits() ? Array(text.utf16) : []
            return
        }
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
