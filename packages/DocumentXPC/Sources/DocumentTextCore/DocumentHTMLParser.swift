import DocumentRecords
import Foundation
import TelegramRust

public enum DocumentHTMLParser {
    public static func importText(data: Data, sanitized: Bool) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        let source = [UInt8](data)
        let baseFlags: UInt64 = sanitized ? 1 : 0
        guard var raw = telegram_document_text_html(baseFlags, source, source.count).bytes else { return nil }
        var reader = DocumentTextBytes(bytes: raw)
        guard var tag = reader.u8() else { return nil }
        if tag == 1 {
            guard let count = reader.u32() else { return nil }
            var second: [UInt8] = []
            DocumentTextBytes.appendU32(count, to: &second)
            for _ in 0 ..< count {
                guard let address = reader.slice() else { return nil }
                DocumentTextBytes.appendSlice(address, to: &second)
                let text = String(decoding: address, as: UTF8.self)
                second.append(DocumentTextPolicy.safeLink(text) != nil ? 1 : 0)
            }
            second.append(contentsOf: source)
            guard let retried = telegram_document_text_html(baseFlags | 2, second, second.count).bytes else { return nil }
            raw = retried
            reader = DocumentTextBytes(bytes: raw)
            guard let nextTag = reader.u8() else { return nil }
            tag = nextTag
        }
        guard tag == 0,
              let textBytes = reader.slice(),
              let linksBytes = reader.slice(),
              let runCount = reader.u32() else { return nil }
        var runs: [DocumentTextRun] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.u32(), let length = reader.u32(), let style = reader.u8() else { return nil }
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
