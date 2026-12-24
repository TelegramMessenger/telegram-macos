import Foundation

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

enum ExportHTMLAssets {
    // Goes over Unicode scalars: a mark after a quote joins it into one character, and a search for the quote doesn't find that.
    static func escape(_ string: String, _ replacements: [Unicode.Scalar: String]) -> String {
        var source = string
        source.makeContiguousUTF8()
        var firstBytes: SIMD4<UInt64> = .zero
        for scalar in replacements.keys {
            guard let byte = UTF8.encode(scalar)?.first else { continue }
            firstBytes[Int(byte >> 6)] |= 1 << UInt64(byte & 63)
        }
        let bytes = source.utf8
        var result = ""
        var copied = bytes.startIndex
        var index = copied
        while index != bytes.endIndex {
            let byte = bytes[index]
            guard firstBytes[Int(byte >> 6)] & 1 << UInt64(byte & 63) != 0, let replacement = replacements[source.unicodeScalars[index]] else {
                index = bytes.index(after: index)
                continue
            }
            result += source[copied ..< index]
            result += replacement
            index = source.unicodeScalars.index(after: index)
            copied = index
        }
        guard copied != bytes.startIndex else { return source }
        result += source[copied...]
        return result
    }

    private static let plainReplacements: [Unicode.Scalar: String] = ["&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;"]
    private static let lineReplacements = plainReplacements.merging(["\n": "<br>"]) { $1 }

    static func escapePlain(_ string: String, convertNewlines: Bool) -> String {
        guard convertNewlines else { return escape(string, plainReplacements) }
        let lines = string.utf8.contains(0x0D) ? string.replacingOccurrences(of: "\r\n", with: "\n", options: .literal) : string
        return escape(lines, lineReplacements)
    }

    static func userpicHtml(colorIndex: Int, initials: String, photoSrc: String?, size: Int) -> String {
        if let photoSrc, !photoSrc.isEmpty {
            return "<img class=\"userpic\" style=\"width: \(size)px; height: \(size)px\" src=\"\(escapePlain(localHref(photoSrc), convertNewlines: false))\"/>\n"
        }
        let bucket = (colorIndex % 8) + 1
        return "<div class=\"userpic userpic\(bucket)\" style=\"width: \(size)px; height: \(size)px\">\n<div class=\"initials\" style=\"line-height: \(size)px\">\(escapePlain(initials, convertNewlines: false))</div>\n</div>\n"
    }

    static func localHref(_ path: String) -> String {
        return path.replacingOccurrences(of: "%", with: "%25", options: .literal).replacingOccurrences(of: "#", with: "%23", options: .literal)
    }

    static func write(to directory: URL, colors: ExportThemeColors?) throws {
        try ExportHTMLTemplate.validate()
        let css = try style(colors)
        let script = try scripts.get()
        try write(css, to: directory.appendingPathComponent("css/style.css"))
        try write(script, to: directory.appendingPathComponent("js/script.js"))
    }

    private static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private static let baseStyle = Result {
        try ExportHTMLTemplate.load("base", "css") + "\n" + ExportHTMLTemplate.load("overrides", "css")
    }

    private static let scripts = Result {
        try ExportHTMLTemplate.load("script", "js") + "\n" + ExportHTMLTemplate.load("lightbox", "js")
    }

    private static func style(_ colors: ExportThemeColors?) throws -> String {
        var css = try baseStyle.get()
        if let colors {
            css += try "\n" + ExportHTMLTemplate.themeStyle.render([
                "background": colors.background,
                "text": colors.text,
                "secondaryText": colors.secondaryText,
                "accent": colors.accent,
                "link": colors.link,
                "surface": colors.surface,
                "border": colors.border,
            ])
        }
        return try css + "\n" + ExportHTMLTemplate.modernStyle.render(["accent": colors?.accent ?? "#4098f0"])
    }
}
