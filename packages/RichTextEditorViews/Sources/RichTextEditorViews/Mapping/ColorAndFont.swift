import AppKit
import LoomUI; import RichTextEditorCore

@available(macOS 12, *)
public extension RGBAColor {
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

@available(macOS 12, *)
public extension NSColor {
    var rgba: RGBAColor {
        guard let c = usingColorSpace(.sRGB) else { return RGBAColor(red: 0, green: 0, blue: 0, alpha: 1) }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBAColor(red: r, green: g, blue: b, alpha: a)
    }
}

@available(macOS 12, *)
public extension StyleSheet {
    func font(for style: ParagraphStyleName, attributes: CharacterAttributes) -> NSFont {
        let traits = fontTraits(for: style, attributes: attributes)
        return FontResolver.font(family: attributes.fontFamily, size: traits.size, bold: attributes.bold,
                                 italic: traits.italic, headingWeight: traits.headingWeight)
    }

    func paragraphStyle(for style: ParagraphStyleName, attributes: ParagraphAttributes,
                        list: ListMembership? = nil) -> NSParagraphStyle {
        let resolved = resolvedParagraph(for: style, attributes: attributes, list: list)
        let ps = NSMutableParagraphStyle()
        switch resolved.alignment {
        case .left: ps.alignment = .left
        case .center: ps.alignment = .center
        case .right: ps.alignment = .right
        case .justified: ps.alignment = .justified
        case .natural: ps.alignment = .natural
        }
        ps.firstLineHeadIndent = CGFloat(resolved.firstLineIndent)
        ps.headIndent = CGFloat(resolved.headIndent)
        ps.paragraphSpacingBefore = CGFloat(resolved.paragraphSpacingBefore)
        ps.paragraphSpacing = CGFloat(resolved.paragraphSpacingAfter)
        ps.lineHeightMultiple = CGFloat(resolved.lineHeightMultiple)
        return ps
    }
}

@available(macOS 12, *)
extension StyleSheet {
    static var quoteButtonInk: CGColor { NSColor.systemBlue.cgColor }
    static var quoteButtonFill: CGColor { NSColor.systemBlue.withAlphaComponent(0.15).cgColor }

    var bodyLineHeight: CGFloat {
        let font = self.font(for: .body, attributes: .plain)
        return font.ascender - font.descender + font.leading
    }

    func makePlaceholderLabel(_ text: String, for style: ParagraphStyleName) -> LoomCoreTextBackend.Label {
        placeholderLabel(text, font: font(for: style, attributes: .plain))
    }

    func quotePreviewAttributes(foreground: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = paragraphStyle(for: .body, attributes: .default).mutableCopy() as! NSMutableParagraphStyle
        paragraph.lineBreakMode = .byTruncatingTail
        return [.font: font(for: .body, attributes: .plain), .foregroundColor: foreground, .paragraphStyle: paragraph]
    }
}

@available(macOS 12, *)
enum FontResolver {
    static func font(family: String?, size: CGFloat, bold: Bool, italic: Bool, headingWeight: StyleSheet.HeadingWeight? = nil) -> NSFont {
        var descriptor: NSFontDescriptor
        if let family, let custom = NSFont(name: family, size: size) {
            descriptor = custom.fontDescriptor
        } else if headingWeight != nil, let serifDesc = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) {
            descriptor = serifDesc
        } else {
            descriptor = NSFont.systemFont(ofSize: size).fontDescriptor
        }
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        if !traits.isEmpty {
            descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(traits))
        }
        if let headingWeight {
            let weight: NSFont.Weight = headingWeight == .bold ? .bold : .medium
            descriptor = descriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: weight]])
        }
        return NSFont(descriptor: descriptor, size: size) ?? NSFont.systemFont(ofSize: size)
    }
}

@available(macOS 12, *)
func placeholderLabel(_ text: String, font: NSFont, color: NSColor? = nil, alignment: NSTextAlignment? = nil) -> LoomCoreTextBackend.Label {
    let text = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: color ?? .placeholderTextColor])
    if let alignment { text.setAlignment(alignment, range: NSRange(location: 0, length: text.length)) }
    return LoomCoreTextBackend.Label(input: text)
}

@available(macOS 12, *)
extension DocumentCanvasSession {
    func performInCurrentAppearance(_ work: () -> Void) {
        effectiveAppearance.performAsCurrentDrawingAppearance(work)
    }

    func mountSpoilerSurface(_ surface: LoomView) {
        spoilerOverlay.addSubview(surface)
    }

    func resolveSpoilerCover(for effect: SpoilerEffect, update: (CGColor) -> Void) {
        let cover = editorAppearance.spoilerCoverColor
        effect.surface.effectiveAppearance.performAsCurrentDrawingAppearance {
            update(cover.cgColor)
        }
    }
}
