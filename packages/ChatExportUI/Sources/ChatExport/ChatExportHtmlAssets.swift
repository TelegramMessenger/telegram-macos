import ExportArchive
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

extension ExportWire {
    static func appendBool(_ value: Bool, to out: inout [UInt8]) { out.append(value ? 1 : 0) }
    static func appendU32(_ value: Int, to out: inout [UInt8]) { appendU32(UInt32(value), to: &out) }
    static func appendI32(_ value: Int32, to out: inout [UInt8]) { appendU32(UInt32(bitPattern: value), to: &out) }
    static func appendI64(_ value: Int64, to out: inout [UInt8]) { appendU64(UInt64(bitPattern: value), to: &out) }
    static func appendF64(_ value: Double, to out: inout [UInt8]) { appendU64(value.bitPattern, to: &out) }
    static func appendOptionalString(_ string: String?, to out: inout [UInt8]) {
        appendBool(string != nil, to: &out)
        if let string { appendString(string, to: &out) }
    }
    static func appendOptionalInt64(_ value: Int?, to out: inout [UInt8]) {
        appendBool(value != nil, to: &out)
        if let value { appendI64(Int64(value), to: &out) }
    }
}

enum ExportHTMLAssets {
    static func escapePlain(_ string: String, convertNewlines: Bool) -> String {
        let utf8 = Array(string.utf8)
        guard let out = telegram_export_text_escape(convertNewlines ? 1 : 0, utf8, utf8.count).bytes else { return string }
        return String(decoding: out, as: UTF8.self)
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
