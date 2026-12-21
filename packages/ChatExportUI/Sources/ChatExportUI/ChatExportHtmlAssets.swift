import Foundation

struct ExportThemeColors {
    let background: String
    public let text: String
    let secondaryText: String
    let accent: String
    public let link: String
    let surface: String
    let border: String
    init(background: String, text: String, secondaryText: String, accent: String, link: String, surface: String, border: String) {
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
