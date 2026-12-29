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
    let count: Int
    private var marks = [UInt8]()

    init?(_ text: String, maximum: Int, hasAttachments: @autoclosure () -> Bool = false, inline: Bool = false) {
        let n = text.utf8.count
        guard n <= 3 * maximum else { return nil }
        if !hasAttachments(), !inline || n <= 256, n == text.utf16.count {
            guard n <= maximum else { return nil }
            count = n
            return
        }
        marks = [UInt8](repeating: 0, count: 4 + (min(n, maximum) + 3) / 4)
        let limits = UInt64(maximum * 2 + (inline ? 1 : 0))
        guard telegram_document_records_units(limits, text, n, &marks, marks.count) == TELEGRAM_RUST_DONE else { return nil }
        count = Int(marks[0]) | Int(marks[1]) << 8 | Int(marks[2]) << 16 | Int(marks[3]) << 24
    }

    private func mark(_ i: Int) -> UInt8 { marks.isEmpty ? 0 : (marks[4 + i / 4] >> ((i % 4) * 2)) & 3 }
    func boundary(_ i: Int) -> Bool { i == count || mark(i) != 1 }
    func attachment(_ i: Int) -> Bool { mark(i) == 2 }
}
