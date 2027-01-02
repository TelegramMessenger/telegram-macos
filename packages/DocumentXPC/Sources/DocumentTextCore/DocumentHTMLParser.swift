import DocumentRecords
import Foundation
import TelegramRust

public enum DocumentHTMLParser {
    public static func importText(data: Data, sanitized: Bool) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        let source = [UInt8](data)
        guard let raw = telegram_document_text_html(sanitized ? 1 : 0, source, source.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        guard let textBytes = reader.slice(),
              let linksBytes = reader.slice(),
              let runCount = reader.items(of: 18) else { return nil }
        var runs: [DocumentTextRun] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.count(), let length = reader.count(), let style = reader.u8() else { return nil }
            let link = reader.span(in: linksBytes)
            runs.append(DocumentTextRun(
                location: location,
                length: length,
                bold: style & 0x1 != 0,
                italic: style & 0x2 != 0,
                underline: style & 0x4 != 0 ? 1 : nil,
                strikethrough: style & 0x8 != 0 ? 1 : nil,
                link: link
            ))
        }
        let output = String(decoding: textBytes, as: UTF8.self)
        let result = DocumentAttributedText(text: output, runs: runs)
        return result.isValid && (!sanitized || result.isSanitized) && (runs.last.map { $0.location + $0.length } ?? 0) == output.utf16.count ? result : nil
    }
}
