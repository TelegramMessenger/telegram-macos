import Foundation
import TelegramRust

package struct ExportThemeColors {
    package let background: String
    public let text: String
    package let secondaryText: String
    package let accent: String
    public let link: String
    package let surface: String
    package let border: String
    package init(background: String, text: String, secondaryText: String, accent: String, link: String, surface: String, border: String) {
        self.background = background
        self.text = text
        self.secondaryText = secondaryText
        self.accent = accent
        self.link = link
        self.surface = surface
        self.border = border
    }
}

enum ExportWire {
    static func appendU8(_ value: UInt8, to out: inout [UInt8]) { out.append(value) }
    static func appendBool(_ value: Bool, to out: inout [UInt8]) { out.append(value ? 1 : 0) }
    static func appendU32(_ value: Int, to out: inout [UInt8]) {
        var v = UInt32(value).littleEndian
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v))
    }
    static func appendI32(_ value: Int32, to out: inout [UInt8]) {
        var v = UInt32(bitPattern: value).littleEndian
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v)); v >>= 8
        out.append(UInt8(truncatingIfNeeded: v))
    }
    static func appendI64(_ value: Int64, to out: inout [UInt8]) {
        var v = UInt64(bitPattern: value).littleEndian
        for _ in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: v)); v >>= 8 }
    }
    static func appendF64(_ value: Double, to out: inout [UInt8]) {
        var v = value.bitPattern.littleEndian
        for _ in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: v)); v >>= 8 }
    }
    static func appendString(_ string: String, to out: inout [UInt8]) {
        let utf8 = string.utf8
        appendU32(utf8.count, to: &out)
        out.append(contentsOf: utf8)
    }
    static func appendOptionalString(_ string: String?, to out: inout [UInt8]) {
        if let string { appendBool(true, to: &out); appendString(string, to: &out) } else { appendBool(false, to: &out) }
    }
    static func appendOptionalInt64(_ value: Int?, to out: inout [UInt8]) {
        if let value { appendBool(true, to: &out); appendI64(Int64(value), to: &out) } else { appendBool(false, to: &out) }
    }
    static func readU32(_ bytes: [UInt8], _ cursor: inout Int) -> Int? {
        guard cursor + 4 <= bytes.count else { return nil }
        let value = UInt32(bytes[cursor]) | (UInt32(bytes[cursor + 1]) << 8) | (UInt32(bytes[cursor + 2]) << 16) | (UInt32(bytes[cursor + 3]) << 24)
        cursor += 4
        return Int(value)
    }
    static func readI64(_ bytes: [UInt8], _ cursor: inout Int) -> Int64? {
        guard cursor + 8 <= bytes.count else { return nil }
        var v: UInt64 = 0
        for i in (0 ..< 8).reversed() { v = (v << 8) | UInt64(bytes[cursor + i]) }
        cursor += 8
        return Int64(bitPattern: v)
    }
    static func readString(_ bytes: [UInt8], _ cursor: inout Int) -> String? {
        guard let length = readU32(bytes, &cursor), cursor + length <= bytes.count else { return nil }
        let value = String(decoding: bytes[cursor ..< cursor + length], as: UTF8.self)
        cursor += length
        return value
    }
}

enum ExportHTMLAssets {
    static func escape(_ string: String, _ replacements: [Unicode.Scalar: String]) -> String {
        var result = ""
        for scalar in string.unicodeScalars { result += replacements[scalar] ?? String(scalar) }
        return result
    }

    static func escapeRust(_ string: String, marks: UInt64) -> String {
        let utf8 = Array(string.utf8)
        guard let out = telegram_export_text_escape(marks, utf8, utf8.count).bytes else { return string }
        return String(decoding: out, as: UTF8.self)
    }

    static func escapePlain(_ string: String, convertNewlines: Bool) -> String {
        escapeRust(string, marks: convertNewlines ? 1 : 0)
    }

    static func localHref(_ path: String) -> String {
        path.replacingOccurrences(of: "%", with: "%25", options: .literal).replacingOccurrences(of: "#", with: "%23", options: .literal)
    }

    static func write(to directory: URL, colors: ExportThemeColors?) throws {
        var input: [UInt8] = []
        if let colors {
            for s in [colors.background, colors.text, colors.secondaryText, colors.accent, colors.link, colors.surface, colors.border] {
                ExportWire.appendString(s, to: &input)
            }
        }
        guard let css = telegram_export_text_style(colors == nil ? 0 : 1, input, input.count).bytes,
              let script = telegram_export_text_script(0, input, 0).bytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try write(css, to: directory.appendingPathComponent("css/style.css"))
        try write(script, to: directory.appendingPathComponent("js/script.js"))
    }

    private static func write(_ bytes: [UInt8], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
    }
}
