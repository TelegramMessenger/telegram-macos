import AppKit
import PlatformServices

public extension PlatformTextAlignment {
    var native: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .justified: return .justified
        case .natural: return .natural
        }
    }
}

final class MacTextStyles: PlatformTextStyles {
    func native(_ image: PlatformImage) -> AnyObject? { image.cgImage }
    func ink(_ color: PlatformColor) -> AnyObject { color.nsColor }
    func shadow(_ value: PlatformTextShadow) -> AnyObject {
        let shadow = NSShadow()
        (shadow.shadowColor, shadow.shadowOffset, shadow.shadowBlurRadius) = (value.color.nsColor, value.offset, value.blur)
        return shadow
    }
    func color(of ink: Any?) -> PlatformColor? { (ink as? NSColor).map { PlatformColor($0) } }

    func paragraph(_ value: PlatformParagraph) -> AnyObject {
        let style = NSMutableParagraphStyle()
        (style.alignment, style.lineBreakMode) = (value.alignment.native, value.truncatesTail ? .byTruncatingTail : .byWordWrapping)
        (style.firstLineHeadIndent, style.headIndent) = (value.firstIndent, value.indent)
        (style.paragraphSpacingBefore, style.paragraphSpacing, style.lineHeightMultiple) = (value.spacingBefore, value.spacingAfter, value.lineHeightMultiple)
        return style
    }

    func font(_ font: AnyObject, bold: Bool?, italic: Bool?, weight: CGFloat?) -> AnyObject {
        guard let font = font as? NSFont else { return font }
        var descriptor = font.fontDescriptor, traits = descriptor.symbolicTraits
        for (trait, isOn) in [(NSFontDescriptor.SymbolicTraits.bold, bold), (.italic, italic)] {
            if isOn == true { traits.insert(trait) } else if isOn == false { traits.remove(trait) }
        }
        if bold != nil || italic != nil { descriptor = descriptor.withSymbolicTraits(traits) }
        if let weight { descriptor = descriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.weight: weight]]) }
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    func isColorGlyphFont(_ font: AnyObject) -> Bool { (font as? NSFont).map { CTFontGetSymbolicTraits($0).contains(.traitColorGlyphs) } ?? false }

    func metrics(of line: NSAttributedString) -> TextLineMetrics {
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(line), &ascent, &descent, &leading)
        return TextLineMetrics(width: width, ascent: ascent, descent: descent, leading: leading)
    }

    private static let spacerLock = NSLock()
    private static var spacers = [TextLineMetrics(width: 0, ascent: 0, descent: 0, leading: 0)]
    private static func spacer(_ index: Int) -> TextLineMetrics { spacerLock.withLock { spacers[index] } }

    func spacer(width: CGFloat, ascent: CGFloat, descent: CGFloat) -> AnyObject? {
        let metrics = TextLineMetrics(width: width, ascent: ascent, descent: descent, leading: 0)
        let index = Self.spacerLock.withLock { () -> Int in
            if let known = Self.spacers.firstIndex(of: metrics) { return known }
            Self.spacers.append(metrics)
            return Self.spacers.count - 1
        }
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { _ in },
                                               getAscent: { MacTextStyles.spacer(Int(bitPattern: $0)).ascent },
                                               getDescent: { MacTextStyles.spacer(Int(bitPattern: $0)).descent },
                                               getWidth: { MacTextStyles.spacer(Int(bitPattern: $0)).width })
        return CTRunDelegateCreate(&callbacks, .init(bitPattern: index))
    }

    func attachment(_ content: PlatformTextAttachment) -> AnyObject { MacTextAttachment(content) }
    func attachment(in value: Any?) -> PlatformTextAttachment? { (value as? MacTextAttachment)?.content }
}

private final class MacTextAttachment: NSTextAttachment {
    let content: PlatformTextAttachment

    init(_ content: PlatformTextAttachment) {
        self.content = content
        super.init(data: nil, ofType: nil)
        image = content.attachmentImage as? NSImage ?? Self.blank
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let blank = NSImage(size: CGSize(width: 1, height: 1), flipped: false) { _ in true }

    @available(macOS 12, *)
    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location _: NSTextLocation, textContainer _: NSTextContainer?,
                                   proposedLineFragment _: CGRect, position _: CGPoint) -> CGRect {
        content.attachmentBounds(for: attributes)
    }
}
