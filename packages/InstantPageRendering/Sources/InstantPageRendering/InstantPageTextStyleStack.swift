import Cocoa
import Postbox

private extension InstantPageFontTraits {
    var nativeFont: NSFont? {
        switch family {
        case .sans:
            let font: NSFont
            switch weight {
            case .bold: font = NSFont.bold(size)
            case .semibold: font = NSFont.semibold(size)
            case .medium: font = NSFont.medium(size)
            case .regular: font = NSFont.normal(size)
            }
            return italic ? NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) : font
        case .weightedSerif:
            let face: NSFont.Weight = weight == .bold ? .bold : weight == .semibold ? .semibold : .medium
            return NSFont.serif(size, weight: face, italic: italic)
        case .serif, .fixed:
            let name = family == .serif ? "Georgia" : "Menlo"
            let suffix = (weight == .bold ? "Bold" : "") + (italic ? "Italic" : "")
            return NSFont(name: suffix.isEmpty ? name : "\(name)-\(suffix)", size: size)
        }
    }
}

public final class InstantPageTextStyleStack {
    private var styles = InstantPageTextStyles<NSColor>()

    public let buttonsEnabled: Bool
    public let media: [MediaId: Media]

    public init(buttonsEnabled: Bool = true, media: [MediaId: Media] = [:]) {
        self.buttonsEnabled = buttonsEnabled
        self.media = media
    }
    
    public func push(_ item: InstantPageTextStyle<NSColor>) {
        styles.push(item)
    }
    
    public func pop() {
        styles.pop()
    }
    
    func span(_ text: String, url: InstantPageUrlItem? = nil) -> InstantPageSpan {
        let style = styles.resolve()
        var span = InstantPageSpan(face: .init(text, font: style.font.nativeFont, color: style.color ?? .black, underline: style.underline))
        span.face.baseline = style.baseline.map { Double($0) }
        span.strike = style.strikethrough
        span.url = url
        span.spacing = style.lineSpacingFactor
        span.anchor = style.anchor
        span.marker = style.marker
        return span
    }
}
