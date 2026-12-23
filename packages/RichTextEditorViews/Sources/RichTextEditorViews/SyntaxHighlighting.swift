import Foundation
import PlatformMac
import PlatformServices

public struct RichTextSyntaxToken: Equatable {
    public let range: NSRange
    public let color: PlatformColor

    public init(range: NSRange, color: PlatformColor) {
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
    func component(_ color: PlatformColor?) -> String {
        guard let color else { return "-" }
        return color.components.map { String(format: "%.4f", Double($0)) }.joined(separator: "/")
    }
    return [
        appearance.isDark ? "dark" : "light",
        component(PlatformColor(appearance.defaultForeground)),
        component(PlatformColor(appearance.secondaryForeground)),
        component(PlatformColor(appearance.linkColor)),
        component(appearance.codeAccent.map { PlatformColor($0) }),
        component(appearance.codeLanguageText.map { PlatformColor($0) }),
        component(PlatformColor(appearance.inlineCodeBackground)),
    ].joined(separator: "|")
}

func richTextNormalizedCodeLanguage(_ language: String?) -> String? {
    guard let language else { return nil }
    let normalized = language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.isEmpty ? nil : normalized
}
