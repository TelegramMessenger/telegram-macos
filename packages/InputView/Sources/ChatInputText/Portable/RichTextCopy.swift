import Foundation
import PlatformServices
import TelegramRust

public struct RichTextCopy {
    public enum Style: Equatable {
        case quote, pre, link(String), bold, italic, underline, strikethrough, code

        fileprivate var code: UInt8 {
            switch self {
            case .quote: return 0
            case .pre: return 1
            case .link: return 2
            case .bold: return 3
            case .italic: return 4
            case .underline: return 5
            case .strikethrough: return 6
            case .code: return 7
            }
        }
    }

    private let text: String
    private let isStyled: Bool
    public let html: String
    public let rtf: String

    public init(_ text: String, styles: [(range: Range<Int>, style: Style)]) {
        self.text = text
        var input: [UInt8] = []
        input.reserveCapacity(16 + text.utf8.count + styles.count * 20)
        draftEditsPut(text, &input)
        draftEditsPut(UInt64(styles.count), &input)
        for mark in styles {
            input.append(mark.style.code)
            draftEditsPut(mark.range, &input)
            if case let .link(url) = mark.style { draftEditsPut(url, &input) }
        }
        if let output = telegram_rich_text_copy(0, input, input.count).bytes,
           let decoded = Self.decode(output) {
            (isStyled, html, rtf) = decoded
        } else {
            (isStyled, html, rtf) = (false, "", "")
        }
    }

    public func write(to pasteboard: PlatformPasteboard, telegram data: Data?) {
        var contents = [(PlatformPasteboardType.string, Data(text.utf8))]
        if isStyled { contents = [(.html, Data(html.utf8)), (.rtf, Data(rtf.utf8))] + contents }
        if let data { contents.append((PlatformPasteboardType("TelegramTextPboardType"), data)) }
        pasteboard.write(contents)
    }

    private static func decode(_ bytes: [UInt8]) -> (Bool, String, String)? {
        var reader = DraftReader(bytes: bytes[...], wordSize: 8)
        guard let styled = reader.bytes.popFirst(), let html = reader.text(), let rtf = reader.text(), reader.bytes.isEmpty else { return nil }
        return (styled != 0, html, rtf)
    }
}
