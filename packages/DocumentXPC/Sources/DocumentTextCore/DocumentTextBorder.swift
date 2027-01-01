import DocumentRecords
import TelegramRust
import Foundation

extension TelegramRustReader {
    mutating func span(in source: ArraySlice<UInt8>) -> String? {
        guard let present = u8(), let start = count(), let end = count() else { return nil }
        guard present == 1, start <= end, end <= source.count else { return nil }
        let base = source.startIndex
        return String(decoding: source[base + start ..< base + end], as: UTF8.self)
    }
}

public enum DocumentRTFParser {
    static let maximumDepth = 256
    static let maximumFonts = 4_096
    static let maximumColors = 4_096
    static let maximumLinkBytes = 2_097_152

    public static func importText(data: Data, sanitized: Bool, flat: Bool = false) -> DocumentAttributedText? {
        var work = 0
        return importText(data: data, sanitized: sanitized, flat: flat, work: &work)
    }

    static func importText(data: Data, sanitized: Bool, flat: Bool = false, work: inout Int) -> DocumentAttributedText? {
        guard !data.isEmpty, data.count <= (sanitized && !flat ? DocumentTextPolicy.maximumInputBytes : DocumentLimits.maximumRichTextBytes) else { return nil }
        let source = [UInt8](data)
        guard let raw = telegram_document_text_rtf(flat ? 2 : sanitized ? 1 : 0, source, source.count).bytes else { return nil }
        var reader = TelegramRustReader(raw)
        guard let measured = reader.u64(), let count = Int(exactly: measured) else { return nil }
        work = count
        guard let text = reader.slice(), let fonts = reader.strings(), let links = reader.strings(),
              let runCount = reader.items(of: 30), runCount <= DocumentLimits.maximumRuns else { return nil }
        var runs: [DocumentTextRun] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.count(), let length = reader.count(),
                  let font = reader.count(), font <= fonts.count, let link = reader.count(), link <= links.count,
                  let size = reader.u64(), let underline = reader.word(UInt16.self), let strike = reader.word(UInt16.self),
                  let alignment = reader.u8(), let style = reader.u8() else { return nil }
            var run = DocumentTextRun(
                location: location, length: length,
                fontName: font == 0 ? nil : fonts[font - 1], fontSize: size == 0 ? nil : Double(bitPattern: size),
                bold: style & 1 != 0, italic: style & 2 != 0, monospaced: style & 4 != 0,
                underline: underline == 0 ? nil : Int(underline), strikethrough: strike == 0 ? nil : Int(strike),
                link: link == 0 ? nil : links[link - 1], alignment: alignment == 255 ? nil : Int(alignment)
            )
            if style & 8 != 0 {
                guard let color = reader.color() else { return nil }
                run.foreground = color
            }
            if style & 16 != 0 {
                guard let color = reader.color() else { return nil }
                run.background = color
            }
            runs.append(run)
        }
        let result = DocumentAttributedText(text: String(decoding: text, as: UTF8.self), runs: runs)
        return reader.offset == raw.count && result.isValid && (!sanitized || result.isSanitized) ? result : nil
    }
}

private extension TelegramRustReader {
    mutating func strings() -> [String]? {
        guard let count = items(of: 4) else { return nil }
        var values: [String] = []
        for _ in 0 ..< count {
            guard let value = string() else { return nil }
            values.append(value)
        }
        return values
    }

    mutating func color() -> [Double]? {
        guard let r = f64(), let g = f64(), let b = f64(), let a = f64() else { return nil }
        return [r, g, b, a]
    }
}
