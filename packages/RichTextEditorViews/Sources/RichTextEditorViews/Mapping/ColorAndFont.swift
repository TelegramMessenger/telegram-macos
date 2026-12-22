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
enum FontResolver {
    static func font(family: String?, size: CGFloat, bold: Bool, italic: Bool, serif: Bool = false, weight: NSFont.Weight = .regular) -> NSFont {
        var descriptor: NSFontDescriptor
        if let family, let custom = NSFont(name: family, size: size) {
            descriptor = custom.fontDescriptor
        } else if serif, let serifDesc = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif) {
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
        if weight != .regular {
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
