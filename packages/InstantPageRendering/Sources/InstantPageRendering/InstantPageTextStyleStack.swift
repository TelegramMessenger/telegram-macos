import Foundation; import Colors; import LoomCore; import LoomUI; import TelegramCore

private extension InstantPageFontTraits {
    var nativeFont: LoomFont? {
        switch family {
        case .sans:
            let font: LoomFont
            switch weight {
            case .bold: font = LoomFont.bold(size)
            case .semibold: font = LoomFont.semibold(size)
            case .medium: font = LoomFont.medium(size)
            case .regular: font = LoomFont.normal(size)
            }
            return italic ? font.italicized() : font
        case .weightedSerif:
            let face: LoomFontWeight = weight == .bold ? .bold : weight == .semibold ? .semibold : .medium
            return LoomFont.serif(size, weight: face, italic: italic)
        case .serif, .fixed:
            #if canImport(CoreText) && !LOOM_PORTABLE
            let name = family == .serif ? "Georgia" : "Menlo"
            let suffix = (weight == .bold ? "Bold" : "") + (italic ? "Italic" : "")
            return LoomFont.named(suffix.isEmpty ? name : "\(name)-\(suffix)", size: size)
            #else
            let design: LoomFontFamily = family == .serif ? .serif : .monospaced
            return design.font(size, weight: weight == .bold ? .bold : .regular, italic: italic)
            #endif
        }
    }
}

public final class InstantPageTextStyleStack {
    private var styles = InstantPageTextStyles<PlatformColor>()

    public let buttonsEnabled: Bool
    public let media: [EngineMedia.Id: EngineMedia]

    public init(buttonsEnabled: Bool = true, media: [EngineMedia.Id: EngineMedia] = [:]) {
        self.buttonsEnabled = buttonsEnabled
        self.media = media
    }
    
    public func push(_ item: InstantPageTextStyle<PlatformColor>) {
        styles.push(item)
    }
    
    public func pop() {
        styles.pop()
    }
    
    func span(_ text: String, url: InstantPageUrlItem? = nil) -> InstantPageSpan {
        let style = styles.resolve()
        var span = InstantPageSpan(face: .init(text, font: style.font.nativeFont, color: (style.color ?? .black).cgColor, underline: style.underline))
        span.face.baseline = style.baseline.map { Double($0) }
        span.strike = style.strikethrough
        span.url = url
        span.spacing = style.lineSpacingFactor
        span.anchor = style.anchor
        span.marker = style.marker
        return span
    }
}
