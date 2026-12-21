import AppKit

public struct RichTextSyntaxToken: Equatable {
    public let range: NSRange
    public let color: NSColor

    public init(range: NSRange, color: NSColor) {
        self.range = range
        self.color = color
    }
}

struct CodeHighlightSpec: Hashable {
    let language: String
    let text: String
}

struct CachedSyntaxHighlight {
    let paletteToken: String
    let tokens: [RichTextSyntaxToken]
}

@available(macOS 12, *)
func richTextSyntaxPaletteToken(_ appearance: EditorAppearance) -> String {
    func component(_ color: NSColor?) -> String {
        guard let color else { return "-" }
        guard let rgb = color.usingColorSpace(.sRGB) else { return String(describing: color) }
        return String(format: "%.4f/%.4f/%.4f/%.4f",
                      Double(rgb.redComponent), Double(rgb.greenComponent),
                      Double(rgb.blueComponent), Double(rgb.alphaComponent))
    }
    return [
        appearance.isDark ? "dark" : "light",
        component(appearance.defaultForeground),
        component(appearance.secondaryForeground),
        component(appearance.linkColor),
        component(appearance.codeAccent),
        component(appearance.codeLanguageText),
        component(appearance.inlineCodeBackground),
    ].joined(separator: "|")
}

func richTextNormalizedCodeLanguage(_ language: String?) -> String? {
    guard let language else { return nil }
    let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty ? nil : normalized
}
