import DocumentRecords
import TelegramRust
import Foundation

struct DocumentTextBytes {
    let bytes: [UInt8]
    var offset = 0

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u16() -> UInt16? {
        guard bytes.count - offset >= 2 else { return nil }
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func u32() -> Int? {
        guard bytes.count - offset >= 4 else { return nil }
        defer { offset += 4 }
        let value = UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
        return Int(exactly: value)
    }

    mutating func u64() -> UInt64? {
        guard bytes.count - offset >= 8 else { return nil }
        defer { offset += 8 }
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    mutating func slice() -> ArraySlice<UInt8>? {
        guard let length = u32(), bytes.count - offset >= length else { return nil }
        defer { offset += length }
        return bytes[offset ..< offset + length]
    }

    mutating func span(in source: ArraySlice<UInt8>) -> String? {
        guard let present = u8(), let start = u32(), let end = u32() else { return nil }
        guard present == 1, start <= end, end <= source.count else { return nil }
        let base = source.startIndex
        return String(decoding: source[base + start ..< base + end], as: UTF8.self)
    }

    static func appendU32(_ value: Int, to out: inout [UInt8]) {
        let word = UInt32(value)
        out.append(UInt8(word & 0xff))
        out.append(UInt8((word >> 8) & 0xff))
        out.append(UInt8((word >> 16) & 0xff))
        out.append(UInt8((word >> 24) & 0xff))
    }

    static func appendSlice(_ bytes: ArraySlice<UInt8>, to out: inout [UInt8]) {
        appendU32(bytes.count, to: &out)
        out.append(contentsOf: bytes)
    }
}

extension UInt8 {
    @inline(__always) var isASCIILetter: Bool { (self | 0x20) &- 0x61 < 26 }

    @inline(__always) var asciiHexDigit: UInt8? {
        if self &- 0x30 < 10 { return self - 0x30 }
        let lower = self | 0x20
        return lower &- 0x61 < 6 ? lower - 0x57 : nil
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
        var reader = DocumentTextBytes(bytes: raw)
        guard let measured = reader.u64(), let count = Int(exactly: measured) else { return nil }
        work = count
        guard let text = reader.slice(), let fonts = reader.strings(), let links = reader.strings(),
              let runCount = reader.u32(), runCount <= DocumentLimits.maximumRuns else { return nil }
        var runs: [DocumentTextRun] = []
        runs.reserveCapacity(runCount)
        for _ in 0 ..< runCount {
            guard let location = reader.u32(), let length = reader.u32(),
                  let font = reader.u32(), font <= fonts.count, let link = reader.u32(), link <= links.count,
                  let size = reader.u64(), let underline = reader.u16(), let strike = reader.u16(),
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

private extension DocumentTextBytes {
    mutating func strings() -> [String]? {
        guard let count = u32() else { return nil }
        var values: [String] = []
        for _ in 0 ..< count {
            guard let value = slice() else { return nil }
            values.append(String(decoding: value, as: UTF8.self))
        }
        return values
    }

    mutating func color() -> [Double]? {
        guard let r = u64(), let g = u64(), let b = u64(), let a = u64() else { return nil }
        return [r, g, b, a].map(Double.init(bitPattern:))
    }
}
