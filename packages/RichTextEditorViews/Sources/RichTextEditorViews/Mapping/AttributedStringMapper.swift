import AppKit
import LoomUI
import RichTextEditorCore

@available(macOS 12, *)
public extension RichTextButtonMetrics {
    var inlineFontWeight: NSFont.Weight {
        get { inlineWeightOverride.map(NSFont.Weight.init(rawValue:)) ?? .medium }
        set { inlineWeightOverride = newValue == .medium ? nil : newValue.rawValue }
    }

    var blockFontWeight: NSFont.Weight {
        get { blockWeightOverride.map(NSFont.Weight.init(rawValue:)) ?? .semibold }
        set { blockWeightOverride = newValue == .semibold ? nil : newValue.rawValue }
    }
}

@available(macOS 12, *)
extension NSAttributedString.Key {
    static let rtInlineCode = NSAttributedString.Key("RTInlineCode")

    static let rtSpoiler = NSAttributedString.Key("RTSpoiler")

    static let rtFormula = NSAttributedString.Key("RTFormula")
}

@available(macOS 12, *)
public struct AttributedStringMapper {
    public let styleSheet: StyleSheet
    public let appearance: EditorAppearance
    public let emojiScale: CGFloat
    public init(styleSheet: StyleSheet = .default, appearance: EditorAppearance = .default, emojiScale: CGFloat = 1.0) { self.styleSheet = styleSheet; self.appearance = appearance; self.emojiScale = emojiScale }

    public func quoteChildrenVariant() -> AttributedStringMapper {
        var s = styleSheet
        s.bodyParagraphSpacingAfter = 0
        return AttributedStringMapper(styleSheet: s, appearance: appearance, emojiScale: emojiScale)
    }

    public func emojiRenderBoost(forFont font: NSFont) -> CGFloat {
        return 4.0 * font.pointSize / 17.0
    }

    public func attributes(for ca: CharacterAttributes, style: ParagraphStyleName) -> [NSAttributedString.Key: Any] {
        if let button = ca.button {
            return [.font: styleSheet.font(for: style, attributes: ca),
                    .attachment: buttonAttachment(button: button, isBlockPill: false, maxWidth: nil)]
        }
        if let emoji = ca.emoji {
            let font = styleSheet.font(for: style, attributes: ca)
            return [.font: font,
                    .attachment: EmojiTextAttachment(ref: emoji, scale: emojiScale,
                                                     renderBoost: emojiRenderBoost(forFont: font))]
        }
        if let latex = ca.formula {
            let font = styleSheet.font(for: style, attributes: ca)
            let color = ca.foreground?.nsColor ?? (style == .caption ? appearance.secondaryForeground : appearance.defaultForeground)
            var dict: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .rtFormula: latex]
            if let att = FormulaTextAttachment(latex: latex, fontSize: font.pointSize, color: color) {
                dict[.attachment] = att
            }
            return dict
        }
        var dict: [NSAttributedString.Key: Any] = [:]
        let font = styleSheet.font(for: style, attributes: ca)
        dict[.font] = font
        dict[.foregroundColor] = ca.foreground?.nsColor ?? (style == .caption ? appearance.secondaryForeground : appearance.defaultForeground)
        if let hl = ca.highlight { dict[.backgroundColor] = hl.nsColor }
        if ca.underline { dict[.underlineStyle] = PendingFormatToggle.underline.enabledValue }
        if ca.strikethrough { dict[.strikethroughStyle] = PendingFormatToggle.strikethrough.enabledValue }
        if let link = ca.link {
            dict[.link] = link
            dict[.foregroundColor] = appearance.linkColor
        }
        if let b = ca.baselineOffset { dict[.baselineOffset] = b }
        if ca.inlineCode {
            dict[.font] = font.inlineCode(true)
            dict[.backgroundColor] = appearance.inlineCodeBackground
            dict[.rtInlineCode] = true
        }
        if ca.spoiler { dict[.rtSpoiler] = true }
        return dict
    }

    private static let defaultSystemFamilyName: String = NSFont.systemFont(ofSize: NSFont.systemFontSize).familyName ?? ""
    private static let defaultSerifFamilyName: String? = {
        let system = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: NSFont.systemFontSize)?.familyName }
    }()

    public func characterAttributes(from dict: [NSAttributedString.Key: Any]) -> CharacterAttributes {
        if let att = dict[.attachment] as? ButtonTextAttachment {
            var ca = CharacterAttributes(); ca.button = att.button; return ca
        }
        if let att = dict[.attachment] as? EmojiTextAttachment {
            var ca = CharacterAttributes(); ca.emoji = att.ref; return ca
        }
        if let latex = dict[.rtFormula] as? String {
            var ca = CharacterAttributes(); ca.formula = latex; return ca
        }
        var ca = CharacterAttributes()
        let isCode = (dict[.rtInlineCode] as? Bool) == true
        if let font = dict[.font] as? NSFont {
            let traits = font.fontDescriptor.symbolicTraits
            ca.bold = traits.contains(.bold)
            ca.italic = traits.contains(.italic)
            if !isCode {
                ca.fontSize = Double(font.pointSize)
                if let family = font.familyName, family != Self.defaultSystemFamilyName, family != Self.defaultSerifFamilyName {
                    ca.fontFamily = family
                }
            }
        }
        if isCode { ca.inlineCode = true }
        let hasLink = dict[.link] != nil
        if !isCode, let bg = dict[.backgroundColor] as? NSColor { ca.highlight = bg.rgba }
        ca.underline = !hasLink && PendingFormatToggle.underline.isEnabled(dict[.underlineStyle])
        ca.strikethrough = PendingFormatToggle.strikethrough.isEnabled(dict[.strikethroughStyle])
        if let link = dict[.link] as? String { ca.link = link }
        else if let url = dict[.link] as? URL { ca.link = url.absoluteString }
        if let b = dict[.baselineOffset] as? Double { ca.baselineOffset = b }
        else if let b = dict[.baselineOffset] as? CGFloat { ca.baselineOffset = Double(b) }
        if (dict[.rtSpoiler] as? Bool) == true { ca.spoiler = true }
        return ca
    }

    public func attributedString(for block: ParagraphBlock) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let paragraphStyle = styleSheet.paragraphStyle(for: block.style, attributes: block.paragraph,
                                                       list: block.list)
        for run in block.runs {
            var attrs = attributes(for: run.attributes, style: block.style)
            attrs[.paragraphStyle] = paragraphStyle
            result.append(NSAttributedString(string: run.text, attributes: attrs))
        }
        return result
    }

    func buttonAttachment(button: ButtonRef, isBlockPill: Bool, maxWidth: CGFloat?,
                          horizontalPadding: CGFloat? = nil) -> ButtonTextAttachment {
        let metrics = RichTextButtonMetrics.default
        let isPlainLink = !isBlockPill && button.isLink
        let defaultPad = isBlockPill ? (button.isLink ? 0.0 : metrics.blockHorizontalPadding)
                                     : (isPlainLink ? 0.0 : metrics.inlineHorizontalPadding)
        let hPad = horizontalPadding ?? defaultPad
        let vPad = isPlainLink ? 0.0 : metrics.verticalPadding
        let fontSize = isBlockPill ? metrics.blockFontSize : metrics.inlineFontSize
        let weight = isBlockPill ? metrics.blockFontWeight : metrics.inlineFontWeight
        let font = NSFont.systemFont(ofSize: fontSize, weight: weight)

        let colors = appearance.resolvedButtonColors(color: button.color,
                                                     isDisabled: button.action == .disabled,
                                                     isLink: button.isLink,
                                                     isBlockPill: isBlockPill)
        var spans: [LoomCoreTextBackend.Label.Span] = []
        for run in button.label where !run.text.isEmpty {
            let attributes = run.attributes
            var runFont = isPlainLink ? styleSheet.font(for: .body, attributes: attributes) : font
            if isPlainLink && attributes.inlineCode && attributes.emoji == nil && attributes.formula == nil && attributes.button == nil {
                runFont = runFont.inlineCode(true)
            }
            var span = LoomCoreTextBackend.Label.Span(run.text, font: runFont)
            if attributes.button == nil {
                if let emoji = attributes.emoji {
                    let base = runFont.ascender - runFont.descender
                    let side = isPlainLink ? base + emojiRenderBoost(forFont: runFont) : base
                    span.metrics = emojiMetrics(font: runFont, side: side)
                    span.attachment = EmojiTextAttachment(ref: emoji, scale: base > 0 ? side / base : emojiScale)
                } else if let latex = attributes.formula {
                    let sourceFont = styleSheet.font(for: .body, attributes: attributes)
                    span.attachment = FormulaTextAttachment(latex: latex, fontSize: sourceFont.pointSize,
                                                            color: attributes.foreground?.nsColor ?? appearance.defaultForeground)
                } else {
                    span.background = attributes.inlineCode ? appearance.inlineCodeBackground.cgColor : attributes.highlight?.nsColor.cgColor
                    span.underline = attributes.underline
                    span.strikethrough = attributes.strikethrough
                    span.link = attributes.link
                    span.baseline = attributes.baselineOffset
                }
            }
            if !isBlockPill && !isPlainLink && span.attachment == nil,
               let smaller = NSFont(descriptor: runFont.fontDescriptor, size: runFont.pointSize * 0.75) {
                var start = run.text.startIndex
                for index in run.text.indices where richTextStringIsSingleEmoji(String(run.text[index])) {
                    if start < index { spans.append(span.replacingText(String(run.text[start..<index]))) }
                    spans.append(span.replacingText(String(run.text[index]), font: smaller))
                    start = run.text.index(after: index)
                }
                if start < run.text.endIndex { spans.append(span.replacingText(String(run.text[start...]))) }
            } else {
                spans.append(span)
            }
        }
        let label = LoomCoreTextBackend.Label(spans: spans, color: colors.label.cgColor)
        let (effective, truncated) = maxWidth.map { label.fitting(width: max(0, $0 - hPad * 2.0)) } ?? (label, false)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let inkWidth = CGFloat(CTLineGetTypographicBounds(effective.line,
                                                          &ascent, &descent, nil))
        if effective.string.isEmpty {
            let emptyFont = isPlainLink ? styleSheet.font(for: .body, attributes: CharacterAttributes()) : font
            ascent = emptyFont.ascender
            descent = -emptyFont.descender
        }
        let size = CGSize(width: inkWidth + hPad * 2.0, height: ascent + descent + vPad * 2.0)
        return ButtonTextAttachment(button: button, label: effective, size: size,
                                    descent: descent + vPad,
                                    horizontalPadding: hPad, isTruncated: truncated, colors: colors)
    }

    private func emojiMetrics(font: NSFont, side: CGFloat) -> CTRunDelegate? {
        struct RunStruct {
            let ascent: CGFloat
            let descent: CGFloat
            let width: CGFloat
        }

        do {
            let extentBuffer = UnsafeMutablePointer<RunStruct>.allocate(capacity: 1)
            extentBuffer.initialize(to: RunStruct(ascent: font.ascender, descent: -font.descender, width: side))
            var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1, dealloc: { pointer in
                pointer.assumingMemoryBound(to: RunStruct.self).deallocate()
            }, getAscent: { pointer -> CGFloat in
                return pointer.assumingMemoryBound(to: RunStruct.self).pointee.ascent
            }, getDescent: { pointer -> CGFloat in
                return pointer.assumingMemoryBound(to: RunStruct.self).pointee.descent
            }, getWidth: { pointer -> CGFloat in
                return pointer.assumingMemoryBound(to: RunStruct.self).pointee.width
            })
            return CTRunDelegateCreate(&callbacks, extentBuffer)
        }
    }

    public func runs(from attr: NSAttributedString) -> [TextRun] {
        var runs: [TextRun] = []
        let nsString = attr.string as NSString
        let full = NSRange(location: 0, length: attr.length)
        attr.enumerateAttributes(in: full, options: []) { dict, range, _ in
            let text = nsString.substring(with: range)
            runs.append(TextRun(text: text, attributes: characterAttributes(from: dict)))
        }
        return runs
    }
}

@available(macOS 12, *)
extension PendingFormatToggle {
    var key: NSAttributedString.Key {
        switch self {
        case .bold, .italic: return .font
        case .strikethrough: return .strikethroughStyle
        case .underline: return .underlineStyle
        case .inlineCode: return .rtInlineCode
        case .spoiler: return .rtSpoiler
        }
    }

    fileprivate var fontTrait: NSFontDescriptor.SymbolicTraits { self == .bold ? .bold : .italic }

    fileprivate var enabledValue: Any {
        switch self {
        case .strikethrough, .underline: return NSUnderlineStyle.single.rawValue
        default: return true
        }
    }

    func isEnabled(_ value: Any?) -> Bool {
        switch self {
        case .bold, .italic: return (value as? NSFont)?.fontDescriptor.symbolicTraits.contains(fontTrait) == true
        case .strikethrough, .underline: return (value as? Int ?? 0) != 0
        case .inlineCode, .spoiler: return value as? Bool ?? false
        }
    }

    func selectionValue(_ value: Any?) -> Bool? {
        guard key == .font else { return isEnabled(value) }
        let font = editorFont(value)
        return font.hasColorGlyphs ? nil : isEnabled(font)
    }
}

private func editorFont(_ value: Any?) -> NSFont {
    (value as? NSFont) ?? NSFont.systemFont(ofSize: 16)
}

@available(macOS 12, *)
extension NSFont {
    fileprivate var hasColorGlyphs: Bool { fontDescriptor.symbolicTraits.contains(.init(rawValue: 1 << 13)) }

    func settingEditorTrait(_ trait: NSFontDescriptor.SymbolicTraits, enabled: Bool) -> NSFont? {
        var traits = fontDescriptor.symbolicTraits
        if enabled { traits.insert(trait) } else { traits.remove(trait) }
        return NSFont(descriptor: fontDescriptor.withSymbolicTraits(traits), size: pointSize)
    }

    fileprivate func inlineCode(_ enabled: Bool) -> NSFont {
        let base: NSFont = enabled ? .monospacedSystemFont(ofSize: pointSize, weight: .regular) : .systemFont(ofSize: pointSize)
        let emphasis = fontDescriptor.symbolicTraits.intersection([.bold, .italic])
        guard !emphasis.isEmpty else { return base }
        let descriptor = base.fontDescriptor
        let traits = descriptor.symbolicTraits.union(emphasis)
        return NSFont(descriptor: descriptor.withSymbolicTraits(traits), size: pointSize) ?? base
    }
}

@available(macOS 12, *)
extension AttributedStringMapper {
    func set(_ format: PendingFormatToggle, enabled: Bool, in storage: NSMutableAttributedString, range: NSRange) {
        let key = format.key
        switch format {
        case .bold, .italic, .inlineCode:
            storage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
                let font = editorFont(value)
                if format == .inlineCode {
                    if enabled {
                        storage.addAttribute(key, value: true, range: subrange)
                        storage.addAttribute(.backgroundColor, value: appearance.inlineCodeBackground, range: subrange)
                    } else {
                        storage.removeAttribute(key, range: subrange)
                        storage.removeAttribute(.backgroundColor, range: subrange)
                    }
                    storage.addAttribute(.font, value: font.inlineCode(enabled), range: subrange)
                } else if !font.hasColorGlyphs, let updated = font.settingEditorTrait(format.fontTrait, enabled: enabled) {
                    storage.addAttribute(.font, value: updated, range: subrange)
                }
            }
        default:
            if enabled { storage.addAttribute(key, value: format.enabledValue, range: range) }
            else { storage.removeAttribute(key, range: range) }
        }
    }

    func applying(_ formats: Set<PendingFormatToggle>, to attributes: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var result = attributes
        var font = editorFont(result[.font])
        for format in [PendingFormatToggle.bold, .italic] where formats.contains(format) {
            if font.hasColorGlyphs { font = .systemFont(ofSize: font.pointSize) }
            font = font.settingEditorTrait(format.fontTrait, enabled: !format.isEnabled(font)) ?? font
        }
        if formats.contains(.inlineCode) {
            let enabled = !PendingFormatToggle.inlineCode.isEnabled(result[.rtInlineCode])
            result[.rtInlineCode] = enabled ? true : nil
            result[.backgroundColor] = enabled ? appearance.inlineCodeBackground : nil
            font = font.inlineCode(enabled)
        }
        result[.font] = font
        for format in [PendingFormatToggle.strikethrough, .underline, .spoiler] where formats.contains(format) {
            result[format.key] = format.isEnabled(result[format.key]) ? nil : format.enabledValue
        }
        return result
    }
}
