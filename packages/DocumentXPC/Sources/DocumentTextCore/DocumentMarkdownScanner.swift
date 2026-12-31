import Foundation
import TelegramRust

public enum DocumentMarkdownScanner {
    static func hasFormula<Units: RandomAccessCollection>(_ units: Units) -> Bool where Units.Element == UInt16, Units.Index == Int {
        DocumentInlineMarkdownParser.check(String(decoding: units, as: UTF16.self), mode: 2)
    }

    static func maskingUnclosedLinks(_ text: String) -> String? {
        guard let raw = telegram_document_text_inline(17, text, text.utf8.count).bytes else { return nil }
        return String(decoding: raw, as: UTF8.self)
    }
}
