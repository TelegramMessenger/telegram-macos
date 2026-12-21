import Cocoa

import Postbox


public enum InstantPageTextStyle {
    case fontSize(CGFloat)
    case lineSpacingFactor(CGFloat)
    case fontSerif(Bool)
    case fontFixed(Bool)
    case bold
    case semibold
    case medium
    case italic
    case underline
    case strikethrough
    case textColor(NSColor)
    case `subscript`
    case superscript
    case markerColor(NSColor)
    case marker
    case anchor(String, Bool)
    case linkColor(NSColor)
    case linkMarkerColor(NSColor)
    case link(Bool)
}

private func instantPageSansFont(
    size: CGFloat,
    bold: Bool,
    semibold: Bool,
    medium: Bool,
    italic: Bool
) -> NSFont {
    let baseFont: NSFont
    switch (bold, semibold, medium) {
    case (true, _, _): baseFont = NSFont.bold(size)
    case (_, true, _): baseFont = NSFont.semibold(size)
    case (_, _, true): baseFont = NSFont.medium(size)
    default: baseFont = NSFont.normal(size)
    }
    return italic ? NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask) : baseFont
}


public final class InstantPageTextStyleStack {
    private var items: [InstantPageTextStyle] = []

    public let buttonsEnabled: Bool
    public let media: [MediaId: Media]

    public init(buttonsEnabled: Bool = true, media: [MediaId: Media] = [:]) {
        self.buttonsEnabled = buttonsEnabled
        self.media = media
    }
    
    public func push(_ item: InstantPageTextStyle) {
        items.append(item)
    }
    
    public func pop() {
        if !items.isEmpty {
            items.removeLast()
        }
    }
    
    func span(_ text: String, url: InstantPageUrlItem? = nil) -> InstantPageSpan {
        var fontSize: CGFloat?
        var fontSerif: Bool?
        var fontFixed: Bool?
        var bold = false
        var semibold = false
        var medium = false
        var italic = false
        var strikethrough = false
        var underline: Bool?
        var color: NSColor?
        var lineSpacingFactor: CGFloat?
        var baselineOffset: CGFloat?
        var markerColor: NSColor?
        var marker = false
        var anchor: InstantPageTextAnchorItem?
        var linkColor: NSColor?
        var linkMarkerColor: NSColor?
        var link: Bool?
        
        for item in self.items.reversed() {
            switch item {
            case let .fontSize(value): fontSize = fontSize ?? value
            case let .fontSerif(value): fontSerif = fontSerif ?? value
            case let .fontFixed(value): fontFixed = fontFixed ?? value
            case .bold: bold = true
            case .semibold: semibold = true
            case .medium: medium = true
            case .italic: italic = true
            case .strikethrough: strikethrough = true
            case .underline: underline = underline ?? true
            case let .textColor(value): color = color ?? value
            case let .lineSpacingFactor(value): lineSpacingFactor = lineSpacingFactor ?? value
            case .subscript:
                if baselineOffset == nil {
                    baselineOffset = 0.35
                    underline = false
                }
            case .superscript:
                if baselineOffset == nil {
                    baselineOffset = -0.35
                }
            case let .markerColor(color): markerColor = markerColor ?? color
            case .marker: marker = true
            case let .anchor(name, empty):
                if anchor == nil {
                    anchor = .init(name: name, empty: empty)
                }
            case let .linkColor(color): linkColor = linkColor ?? color
            case let .linkMarkerColor(color): linkMarkerColor = linkMarkerColor ?? color
            case let .link(instant): link = link ?? instant
            }
        }
        
        let font: NSFont?
        var baseline: CGFloat?
        
        var parsedFontSize = fontSize ?? 16.0
        
        if let baselineOffset = baselineOffset {
            baseline = round(parsedFontSize * baselineOffset)
            parsedFontSize = round(parsedFontSize * 0.85)
        }
        
        if fontSerif == true, semibold || medium {
            let weightedFace: NSFont.Weight = semibold ? .semibold : .medium
            font = NSFont.serif(parsedFontSize, weight: bold ? .bold : weightedFace, italic: italic)
        } else if fontSerif == true || fontFixed == true {
            let fontName: String
            switch (fontSerif == true, bold, italic) {
            case (true, true, true): fontName = "Georgia-BoldItalic"
            case (true, true, false): fontName = "Georgia-Bold"
            case (true, false, true): fontName = "Georgia-Italic"
            case (true, false, false): fontName = "Georgia"
            case (false, true, true): fontName = "Menlo-BoldItalic"
            case (false, true, false): fontName = "Menlo-Bold"
            case (false, false, true): fontName = "Menlo-Italic"
            case (false, false, false): fontName = "Menlo"
            }
            font = NSFont(name: fontName, size: parsedFontSize)
        } else {
            font = instantPageSansFont(size: parsedFontSize, bold: bold, semibold: semibold, medium: medium, italic: italic)
        }
        
        let ink = link != nil ? linkColor ?? color : color
        var span = InstantPageSpan(face: .init(text, font: font, color: ink ?? .black, underline: underline == true))
        span.face.baseline = baseline.map { Double($0) }
        span.strike = strikethrough
        span.url = url
        span.spacing = lineSpacingFactor
        span.anchor = anchor
        if link == true && linkColor != nil { span.marker = linkMarkerColor }
        if marker, let markerColor { span.marker = markerColor }
        return span
    }
}
