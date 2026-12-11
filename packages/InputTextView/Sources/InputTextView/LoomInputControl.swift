import Cocoa
import CoreText
import FoundationUtils
import InputDataUI
import LoomNative
import TGUIKit
import TGModernGrowingTextView
import TelegramTheme
import LoomCore
import LoomUI

private final class LoomSecureField: NSSecureTextField {
    var caretColor: NSColor = .textColor

    override func becomeFirstResponder() -> Bool {
        let success = super.becomeFirstResponder()
        if success {
            (currentEditor() as? NSTextView)?.insertionPointColor = caretColor
        }
        return success
    }
}

private final class LoomInputSuffixView: Control {
    private static let document = Document(
        state: [StateSlot(name: "spans", initial: .list([])), StateSlot(name: "smooth", initial: .bool(false))],
        exprs: [Expr(code: [.slot(0)]), Expr(code: [.slot(1)])],
        nodes: [Node(kind: .text, props: [
            Prop(.spans, .expr(0)), Prop(.smoothFonts, .expr(1)),
            Prop(.accessibilityRole, .constant(.string("none")))
        ])],
        meta: LoomRecord(["background": .string("clear"), "acceptsFocus": .bool(false), "structuralAnimation": .int(0)])
    )

    private let hostText = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private let loom: LoomView
    private var attributedText: NSAttributedString?

    required init(frame frameRect: NSRect) {
        loom = LoomView(document: Self.document, trust: .app, rendersInitially: false, hostTextRegistry: hostText)
        super.init(frame: frameRect)
        userInteractionEnabled = false
        clipsToBounds = false
        loom.clipsToBounds = false
        loom.acceptsFocus = false
        loom.backgroundToken = "clear"
        addSubview(loom)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === loom ? self : hit
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else {
            super.mouseDown(with: event)
        }
    }

    override func isAccessibilityElement() -> Bool {
        TGUIKitAccessibility.isEnabled && !TGUIKitAccessibility.isVisuallyHidden(self) && accessibilityText != nil
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        TGUIKitAccessibility.isEnabled ? .staticText : super.accessibilityRole()
    }

    override func accessibilityChildren() -> [Any]? { [] }
    override func accessibilityLabel() -> String? { nil }
    override func accessibilityValue() -> Any? { accessibilityText }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformPress) {
            return !TGUIKitAccessibility.isEnabled || userInteractionEnabled
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    private var accessibilityText: String? {
        guard let attributedText else { return nil }
        let text = TGUIKitAccessibility.trimmingTrailingChevron(TGUIKitAccessibility.spokenText(attributedText))
        return text.isEmpty ? nil : text
    }

    private static func attributed(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.normal(.text), .foregroundColor: theme.colors.grayText])
    }

    static func shape(_ text: String) -> LoomHostTextLayout? {
        shape(attributed(text))
    }

    private static func shape(_ text: NSAttributedString) -> LoomHostTextLayout? {
        TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural)
    }

    func update(_ text: String) {
        let attributed = Self.attributed(text)
        guard attributedText?.isEqual(to: attributed) != true else { return }
        attributedText = attributed
        guard let layout = Self.shape(attributed) else {
            hostText.unregister("suffix")
            setFrameSize(.zero)
            loom.runtime.set("spans", .list([]))
            loom.updateNow()
            return
        }
        setFrameSize(layout.size)
        let generation = hostText.register("suffix", layout.withPaletteIdentity(loom.theme.identity))
        loom.performPresentationUpdate {
            loom.frame = bounds
            loom.runtime.set("smooth", .bool(backingScaleFactor == 1))
            loom.runtime.set("spans", .list([.record([
                "text": .string(text), "host": .string("suffix"), "gen": .int(Int(generation))
            ])]))
        }
        loom.updateNow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshSmoothing()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshSmoothing()
    }

    private func refreshSmoothing() {
        let smoothing = Value.bool(backingScaleFactor == 1)
        guard loom.runtime.value(of: "smooth") != smoothing else { return }
        loom.runtime.set("smooth", smoothing)
        loom.updateNow()
    }

    static func draw(_ layout: LoomHostTextLayout, in context: CGContext, at origin: CGPoint, backingScale: CGFloat) {
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSmoothing(backingScale == 1)
        context.setShouldSmoothFonts(backingScale == 1)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (line, position) in zip(layout.lines, layout.origins) {
            context.textPosition = position
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }
}

private final class LoomInputContainer: NSView {
    var layoutSuffix: (() -> Void)?

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        for subview in subviews where !(subview is LoomInputSuffixView) { subview.frame = bounds }
        layoutSuffix?()
    }
}

public final class LoomInputControl: NSObject, LoomSecretInput, LoomMutableTextInput, TGModernGrowingDelegate, NSTextFieldDelegate {
    private let container = LoomInputContainer()
    private var textView: TGModernGrowingTextView?
    private var secureField: LoomSecureField?
    private let changed: (Value) -> Void
    private let usesHostedSuffix: Bool
    private var secure = false
    private var limit = 0
    private var lineCap: CGFloat?
    private var allow = ""
    private var prefix = ""
    private var suffixView: LoomInputSuffixView?
    private var value = ""
    private var placeholder: String?
    private var fieldPlaceholderColor: CGColor?
    static let placeholderColorToken = "fieldPlaceholder"
    static let caretColorToken = "fieldCaret"
    static let linkColorToken = "fieldLink"

    private var paletteKey: (ink: CGColor, text: CGColor?, card: CGColor?)?
    private var fieldCaretColor: NSColor?
    private var fieldLinkColor: NSColor?
    private var fieldStyle = LoomInputFieldStyle()
    private var applying = false
    private var isSecret = false

    public var onSubmit: ((String) -> Void)?
    public var allowsTextMutation: (() -> Bool)?

    private var textMutationAllowed: Bool { allowsTextMutation?() ?? true }

    public var view: NSView { container }

    public var responder: NSResponder? {
        secure ? secureField : textView?.inputView
    }

    public convenience init(_ element: Element, changed: @escaping (Value) -> Void) {
        self.init(usesHostedSuffix: false, changed: changed)
    }

    private init(usesHostedSuffix: Bool, changed: @escaping (Value) -> Void) {
        self.usesHostedSuffix = usesHostedSuffix
        self.changed = changed
        super.init()
    }

    public static func hostingSuffixText(in base: LoomUIEnvironment, fieldID: String) -> LoomUIEnvironment {
        base.derived {
            var context = base.refreshTheme()
            let make = context.makeNativeControl
            let preview = context.previewNativeControl
            let theme = context.theme
            func matches(_ element: Element) -> Bool {
                if case .record = element.style.rich { return false }
                return element.kind == .textField && element.style.id == fieldID
            }
            context.makeNativeControl = { element, changed in
                if matches(element) { return LoomInputControl(usesHostedSuffix: true, changed: changed) }
                return make?(element, changed)
            }
            context.previewNativeControl = { element, size, scale in
                if matches(element) {
                    return self.preview(element, size: size, scale: scale, theme: theme, usesHostedSuffix: true)
                }
                return preview?(element, size, scale)
            }
            return context
        }
    }

    public static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard maxWidth.isFinite else { return nil }
        let width = maxWidth + 2
        let font = fieldStyle(element.style, theme: nil).font
        if element.style.secure {
            let bullet = NSAttributedString(string: "•", attributes: [.font: NSFont.normal((font?.pointSize ?? 15.0) + 3.22)])
            return CGSize(width: maxWidth, height: max(22, bullet.sizeFittingWidth(width).height) - 6)
        }
        let height = max(16, textHeight(element.style.prefix + element.style.text, width: width, font: font ?? NSFont.normal(.text)))
        guard let cap = lineCap(element.style, font: font ?? NSFont.normal(.text)) else { return CGSize(width: maxWidth, height: height) }
        return CGSize(width: maxWidth, height: min(height, cap))
    }

    static func lineCap(_ style: ElementStyle, font: NSFont) -> CGFloat? {
        guard style.lineLimit >= 2, !style.secure else { return nil }
        return max(16, ceil(metrics(font).line * CGFloat(style.lineLimit)))
    }

    private final class LineMetrics {
        let font: NSFont
        let attributes: [NSAttributedString.Key: Any]
        let empty: CGFloat
        let line: CGFloat
        let advances: [CGFloat]

        init(font: NSFont) {
            self.font = font
            attributes = [.font: font]
            empty = NSAttributedString(string: "", attributes: attributes).sizeFittingWidth(10000).height
            line = NSAttributedString(string: "A", attributes: attributes).sizeFittingWidth(10000).height
            var characters = (UniChar(0x20)..<UniChar(0x7F)).map { $0 }
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            var sizes = [CGSize](repeating: .zero, count: characters.count)
            if CTFontGetGlyphsForCharacters(font as CTFont, &characters, &glyphs, characters.count) {
                CTFontGetAdvancesForGlyphs(font as CTFont, .horizontal, glyphs, &sizes, glyphs.count)
                advances = sizes.map { $0.width }
            } else {
                advances = []
            }
        }

        func fitsOneLine(_ text: String, width: CGFloat) -> Bool {
            guard !advances.isEmpty else { return false }
            let limit = width - LoomInputControl.lineFragmentPadding * 2
            var total = LoomInputControl.kerningSlack
            for byte in text.utf8 {
                guard byte >= 0x20, byte < 0x7F else { return false }
                total += advances[Int(byte) - 0x20] + LoomInputControl.kerningSlackPerCharacter
                if total > limit { return false }
            }
            return true
        }
    }

    private static var lineMetrics: LineMetrics?
    private static let lineFragmentPadding: CGFloat = 5
    private static let kerningSlack: CGFloat = 2
    private static let kerningSlackPerCharacter: CGFloat = 0.5

    private static func metrics(_ font: NSFont) -> LineMetrics {
        if Thread.isMainThread, let metrics = lineMetrics, metrics.font == font { return metrics }
        let metrics = LineMetrics(font: font)
        if Thread.isMainThread { lineMetrics = metrics }
        return metrics
    }

    private struct MeasuredText {
        let text: String
        let width: CGFloat
        let font: NSFont
        let height: CGFloat
        let lastLine: String?
    }

    private static var measuredTexts: [MeasuredText] = []
    private static let measuredTextsLimit = 16

    static func textHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        let metrics = metrics(font)
        if text.isEmpty { return metrics.empty }
        if metrics.fitsOneLine(text, width: width) { return metrics.line }
        guard Thread.isMainThread else {
            return NSAttributedString(string: text, attributes: metrics.attributes).sizeFittingWidth(width).height
        }
        var text = text
        text.makeContiguousUTF8()
        let count = text.utf8.count
        if let index = measuredTexts.firstIndex(where: { $0.width == width && $0.font == font && $0.text.utf8.count == count && $0.text.utf8.elementsEqual(text.utf8) }) {
            let measured = measuredTexts[index]
            if index > 0 {
                measuredTexts.remove(at: index)
                measuredTexts.insert(measured, at: 0)
            }
            return measured.height
        }
        if let height = appendedHeight(text, width: width, font: font, metrics: metrics) {
            return height
        }
        let measured = layoutHeight(text, width: width, metrics: metrics)
        remember(MeasuredText(text: text, width: width, font: font, height: measured.height, lastLine: measured.lastLine))
        return measured.height
    }

    private static func appendedHeight(_ text: String, width: CGFloat, font: NSFont, metrics: LineMetrics) -> CGFloat? {
        let utf8 = text.utf8
        guard let base = measuredTexts.first(where: { $0.lastLine != nil && $0.width == width && $0.font == font && $0.text.utf8.count < utf8.count && utf8.starts(with: $0.text.utf8) }), let lastLine = base.lastLine else { return nil }
        let line = lastLine + String(decoding: utf8.dropFirst(base.text.utf8.count), as: UTF8.self)
        guard metrics.fitsOneLine(line, width: width) else { return nil }
        remember(MeasuredText(text: text, width: width, font: font, height: base.height, lastLine: line))
        return base.height
    }

    private static func remember(_ measured: MeasuredText) {
        measuredTexts.insert(measured, at: 0)
        if measuredTexts.count > measuredTextsLimit {
            measuredTexts.removeLast(measuredTexts.count - measuredTextsLimit)
        }
    }

    private static func layoutHeight(_ text: String, width: CGFloat, metrics: LineMetrics) -> (height: CGFloat, lastLine: String?) {
        let storage = NSTextStorage(attributedString: NSAttributedString(string: text, attributes: metrics.attributes))
        let size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        let container = NSTextContainer(size: size)
        let manager = NSLayoutManager()
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        _ = manager.glyphRange(forBoundingRect: CGRect(origin: .zero, size: size), in: container)
        let height = manager.usedRect(for: container).size.height
        let glyphs = manager.numberOfGlyphs
        guard glyphs > 0, text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return (height, nil) }
        var lineGlyphs = NSRange(location: 0, length: 0)
        _ = manager.lineFragmentRect(forGlyphAt: glyphs - 1, effectiveRange: &lineGlyphs)
        let lineCharacters = manager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)
        var lastLine = (text as NSString).substring(with: lineCharacters)
        lastLine.makeContiguousUTF8()
        return (height, lastLine)
    }

    private static func fontWeight(_ name: String?) -> NSFont.Weight {
        switch name {
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        default: return .regular
        }
    }

    static func fieldStyle(_ style: ElementStyle, theme loomTheme: LoomTheme?) -> LoomInputFieldStyle {
        var result = LoomInputFieldStyle()
        if style.fontSet, let size = style.font.size {
            result.font = NSFont.systemFont(ofSize: size, weight: fontWeight(style.font.weight))
        }
        switch style.textAlign {
        case .center: result.alignment = .center
        case .end: result.alignment = .right
        default: result.alignment = .natural
        }
        if let background = style.background, let loomTheme {
            result.background = NSColor(cgColor: loomTheme.color(background, default: "card"))
        }
        return result
    }

    public func frame(for rect: CGRect) -> CGRect {
        LoomInputControl.frame(for: rect, secure: secure)
    }

    private static func frame(for rect: CGRect, secure: Bool) -> CGRect {
        if secure {
            return CGRect(x: rect.minX - 1, y: rect.minY, width: rect.width + 2, height: rect.height + 10)
        }
        let height = max(34, rect.height + 1)
        return CGRect(x: rect.minX - 5, y: rect.height <= 16 ? rect.minY - 8 : rect.minY, width: rect.width + 2, height: height)
    }

    private static let placeholderField: NSTextField = {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.isSelectable = false
        field.isEditable = false
        field.isEnabled = false
        field.isContinuous = false
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 0
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        return field
    }()

    private static let secureField: NSSecureTextField = {
        let field = NSSecureTextField()
        field.isBordered = false
        field.isBezeled = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.isEditable = true
        field.isSelectable = true
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        return field
    }()

    static func hasColorGlyphs(_ string: String) -> Bool {
        guard string.unicodeScalars.contains(where: { $0.value > 0xFF && $0.properties.isEmoji }) else { return false }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: NSFont.normal(.text)]))
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return false }
        return runs.contains { run in
            guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return false }
            return CTFontGetSymbolicTraits(font as! CTFont).contains(.traitColorGlyphs)
        }
    }

    public static func preview(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme) -> LoomNativePreview? {
        preview(element, size: size, scale: scale, theme: loomTheme, usesHostedSuffix: false)
    }

    private static func preview(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme, usesHostedSuffix: Bool) -> LoomNativePreview? {
        let style = element.style
        let frame = self.frame(for: CGRect(origin: .zero, size: size), secure: style.secure)
        let shown = style.secure ? style.text : style.prefix + style.text
        guard style.secure || !shown.isEmpty || !style.placeholder.isEmpty else { return LoomNativePreview(frame: frame, image: nil) }
        if !style.secure, hasColorGlyphs(shown.isEmpty ? style.placeholder : shown) { return nil }
        let pw = Int((frame.width * scale).rounded(.up)), ph = Int((frame.height * scale).rounded(.up))
        guard pw > 0, ph > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: bitmapRowBytes(width: pw), space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        defer { NSGraphicsContext.current = previous }
        let colors = theme.colors
        let ink = NSColor(cgColor: loomTheme.color(element.effectiveForeground, default: "text")) ?? colors.text
        let placeholderColor = loomTheme.colors[placeholderColorToken].flatMap { NSColor(cgColor: $0) } ?? colors.grayText
        let bounds = CGRect(origin: .zero, size: frame.size)
        let custom = fieldStyle(style, theme: loomTheme)
        if style.secure {
            let field = secureField
            field.frame = bounds
            field.font = custom.font ?? .normal(13)
            field.alignment = custom.alignment
            field.drawsBackground = custom.drawsBackground
            field.backgroundColor = custom.background ?? colors.background
            field.textColor = ink
            field.placeholderAttributedString = NSAttributedString(string: style.placeholder, attributes: [.font: custom.font ?? NSFont.light(.text), .foregroundColor: placeholderColor, .paragraphStyle: custom.paragraph])
            field.stringValue = style.text
            field.cell?.draw(withFrame: bounds, in: field)
            field.stringValue = ""
        } else if !shown.isEmpty {
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let storage = NSTextStorage(string: shown, attributes: [.font: custom.font ?? NSFont.normal(.text), .foregroundColor: ink, .paragraphStyle: custom.paragraph])
            let manager = NSLayoutManager()
            let container = NSTextContainer(size: CGSize(width: bounds.width, height: .greatestFiniteMagnitude))
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            let range = manager.glyphRange(for: container)
            let used = manager.usedRect(for: container)
            let origin = CGPoint(x: 0, y: bounds.height <= 34 ? CGFloat(roundf(Float((bounds.height - used.height) / 2 - 1))) : 0)
            manager.drawBackground(forGlyphRange: range, at: origin)
            manager.drawGlyphs(forGlyphRange: range, at: origin)
            if usesHostedSuffix, !style.suffix.isEmpty, let layout = LoomInputSuffixView.shape(style.suffix) {
                let text = manager.boundingRect(forGlyphRange: range, in: container).offsetBy(dx: origin.x, dy: origin.y)
                let at = CGPoint(x: text.maxX, y: floorToScreenPixels(scale, text.midY - layout.size.height / 2))
                LoomInputSuffixView.draw(layout, in: ctx, at: at, backingScale: System.backingScale)
            }
        } else {
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let field = placeholderField
            let string = NSAttributedString(string: style.placeholder, attributes: [.font: custom.font ?? NSFont.normal(.text), .foregroundColor: placeholderColor])
            field.attributedStringValue = string
            let measured = string.size()
            let start: CGFloat = 4
            let width = max(0, min(bounds.width - start, measured.width + 10))
            let x: CGFloat = custom.alignment == .right ? max(start, bounds.width - width) : custom.alignment == .center ? max(start, floor((bounds.width - width) / 2)) : start
            let rect = CGRect(x: x, y: CGFloat(fabsf(roundf(Float((bounds.height - measured.height) / 2)))), width: width, height: measured.height)
            field.frame = rect
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.minY)
            field.cell?.draw(withFrame: CGRect(origin: .zero, size: rect.size), in: field)
            ctx.restoreGState()
        }
        return LoomNativePreview(frame: frame, image: ctx.makeImage())
    }

    public func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        let style = element.style
        limit = style.limit
        allow = style.allow
        prefix = style.secure ? "" : style.prefix
        let secret = !style.secretField.isEmpty
        isSecret = secret
        container.setAccessibilitySubrole(secret ? .secureTextField : nil)
        if !secret { value = style.text }
        defer { updateSuffixView(style.secure ? "" : style.suffix) }
        let ink = loomTheme.color(element.effectiveForeground, default: "text")
        let inkColor = NSColor(cgColor: ink) ?? theme.colors.text
        let key = (ink: ink, text: loomTheme.colorOrNil(.token("text")), card: loomTheme.colorOrNil(.token("card")))
        let caret = loomTheme.colors[Self.caretColorToken].flatMap { NSColor(cgColor: $0) }
        let link = loomTheme.colors[Self.linkColorToken].flatMap { NSColor(cgColor: $0) }
        let editingColorsChanged = fieldCaretColor != caret || fieldLinkColor != link
        fieldCaretColor = caret
        fieldLinkColor = link
        let cap = LoomInputControl.lineCap(style, font: LoomInputControl.fieldStyle(style, theme: nil).font ?? NSFont.normal(.text))
        if style.secure != secure || (textView == nil && secureField == nil) || (cap == nil) != (lineCap == nil) {
            secure = style.secure
            lineCap = cap
            paletteKey = key
            install(textColor: inkColor)
            placeholder = nil
        } else if cap != lineCap {
            lineCap = cap
            if let cap { textView?.max_height = Int32(max(34, cap + 2)) }
        }
        if let allowsTextMutation {
            let editable = allowsTextMutation()
            textView?.inputView.isEditable = editable
            secureField?.isEditable = editable
        }
        let custom = LoomInputControl.fieldStyle(style, theme: loomTheme)
        if paletteKey == nil || paletteKey?.text != key.text || paletteKey?.card != key.card || editingColorsChanged || custom != fieldStyle {
            paletteKey = key
            fieldStyle = custom
            applyColors(textColor: inkColor)
            placeholder = nil
        } else if paletteKey?.ink != key.ink {
            paletteKey = key
            applyTextColor(inkColor)
        }
        let shownPlaceholder = prefix.isEmpty ? style.placeholder : ""
        let placeholderColor = loomTheme.colors[Self.placeholderColorToken]
        if placeholder != shownPlaceholder || fieldPlaceholderColor != placeholderColor {
            placeholder = shownPlaceholder
            fieldPlaceholderColor = placeholderColor
            applyPlaceholder(shownPlaceholder)
        }
        applying = true
        defer { applying = false }
        if let field = secureField, secure {
            if !secret, field.stringValue != style.text { field.stringValue = style.text }
        } else if !secret, let textView = textView, textView.string() != prefix + style.text {
            let shown = prefix + style.text
            textView.animates = false
            textView.setString(shown, animated: false)
            textView.update(false)
            textView.animates = true
            if let window = textView.window, window.firstResponder === textView.inputView {
                textView.setSelectedRange(NSRange(location: shown.utf16.count, length: 0))
            }
        }
    }

    private func updateSuffixView(_ text: String) {
        guard usesHostedSuffix, !text.isEmpty, textView != nil else {
            suffixView?.removeFromSuperview()
            suffixView = nil
            return
        }
        let view = suffixView ?? {
            let view = LoomInputSuffixView(frame: .zero)
            container.addSubview(view)
            suffixView = view
            return view
        }()
        view.update(text)
        layoutSuffixView()
    }

    private func layoutSuffixView() {
        guard let view = suffixView, let inputView = textView?.inputView, let manager = inputView.layoutManager, let textContainer = inputView.textContainer else { return }
        let range = manager.glyphRange(for: textContainer)
        let text = manager.boundingRect(forGlyphRange: range, in: textContainer).offsetBy(dx: inputView.textContainerOrigin.x, dy: inputView.textContainerOrigin.y)
        let rect = container.convert(text, from: inputView)
        view.setFrameOrigin(NSMakePoint(rect.maxX, floorToScreenPixels(container.backingScaleFactor, rect.midY - view.frame.height / 2)))
    }

    private var placeholderColor: NSColor {
        fieldPlaceholderColor.flatMap { NSColor(cgColor: $0) } ?? theme.colors.grayText
    }

    private func install(textColor: NSColor) {
        if secure {
            textView?.removeFromSuperview()
            textView = nil
            let field = LoomSecureField(frame: container.bounds)
            field.isBordered = false
            field.isBezeled = false
            field.focusRingType = .none
            field.drawsBackground = fieldStyle.drawsBackground
            field.isEditable = true
            field.isSelectable = true
            field.cell?.usesSingleLineMode = true
            field.cell?.isScrollable = true
            field.delegate = self
            secureField = field
            applyColors(textColor: textColor)
            container.addSubview(field)
            if isSecret, !value.isEmpty { field.stringValue = value }
        } else {
            secureField?.removeFromSuperview()
            secureField = nil
            self.textView?.removeFromSuperview()
            let textView: TGModernGrowingTextView = TGModernGrowingTextView(frame: container.bounds, unscrollable: lineCap == nil)
            textView.max_height = lineCap.map { Int32(max(34, $0 + 2)) } ?? 10000
            textView.delegate = self
            self.textView = textView
            applyColors(textColor: textColor)
            container.addSubview(textView, positioned: .below, relativeTo: nil)
            if isSecret, !value.isEmpty {
                let wasApplying = applying
                applying = true
                textView.animates = false
                textView.setString(prefix + value, animated: false)
                textView.update(false)
                textView.animates = true
                applying = wasApplying
            }
        }
        container.layoutSuffix = { [weak self] in
            self?.layoutSuffixView()
        }
    }

    private func applyTextColor(_ textColor: NSColor) {
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        if let textView = textView {
            textView.textColor = textColor
            textView.cursorColor = fieldCaretColor ?? theme.colors.indicatorColor
        }
        if let field = secureField {
            field.textColor = textColor
        }
    }

    private func applyColors(textColor: NSColor) {
        let colors = theme.colors
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        if let textView = textView {
            textView.textFont = fieldStyle.font ?? .normal(.text)
            textView.textColor = textColor
            textView.cursorColor = fieldCaretColor ?? colors.indicatorColor
            textView.linkColor = fieldLinkColor ?? colors.accent
            textView.setBackgroundColor(fieldStyle.background ?? colors.background)
            textView.inputView.alignment = fieldStyle.alignment
        }
        if let field = secureField {
            field.font = fieldStyle.font ?? .normal(13)
            field.alignment = fieldStyle.alignment
            field.drawsBackground = fieldStyle.drawsBackground
            field.backgroundColor = fieldStyle.background ?? colors.background
            field.textColor = textColor
            field.caretColor = fieldCaretColor ?? colors.indicatorColor
            (field.currentEditor() as? NSTextView)?.insertionPointColor = field.caretColor
        }
    }

    private func applyPlaceholder(_ text: String) {
        let font: NSFont = fieldStyle.font ?? (secure ? .light(.text) : .normal(.text))
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: placeholderColor, .paragraphStyle: fieldStyle.paragraph])
        if let field = secureField {
            field.placeholderAttributedString = attributed
            field.setAccessibilityLabel(text.isEmpty ? nil : text)
        }
        if let textView = textView {
            textView.setPlaceholderAttributedString(attributed, update: false)
            textView.inputView.setAccessibilityLabel(text.isEmpty ? nil : text)
            textView.needsDisplay = true
        }
    }

    public var secretText: String {
        secureField?.stringValue ?? editable(textView?.string() ?? "")
    }

    public func setSecretText(_ text: String) {
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        value = text
        if let field = secureField, secure {
            field.stringValue = text
        } else if let textView = textView {
            textView.animates = false
            textView.setString(prefix + text, animated: false)
            textView.update(false)
            textView.animates = true
        }
    }

    public func submitSecretText() {
        guard textMutationAllowed else { return }
        onSubmit?(secretText)
    }

    public func shake() {
        if let field = secureField {
            field.shake(beep: false)
            field.selectText(nil)
        }
        if let textView = textView {
            textView.shake(beep: false)
            textView.setSelectedRange(NSMakeRange(0, textView.string().length))
        }
        NSSound.beep()
    }

    public func shake(silent: Bool) {
        guard silent else {
            shake()
            return
        }
        secureField?.shake(beep: false)
        textView?.shake(beep: false)
    }

    public func textViewAllowsReplacementText(_ replacementText: String) -> Bool {
        applying || (textMutationAllowed && LoomTextFilter.allows(allow, replacementText))
    }

    public func textViewHeightChanged(_ height: CGFloat, animated: Bool) {}

    public func textViewEnterPressed(_ event: NSEvent) -> Bool {
        guard textMutationAllowed, InputDataUIHooks.shared.checkSendingAbility(event) else { return false }
        onSubmit?(editable(textView?.string() ?? ""))
        return true
    }

    private func editable(_ string: String) -> String {
        guard !prefix.isEmpty else { return string }
        guard string.hasPrefix(prefix) else { return value }
        return String(string.dropFirst(prefix.count))
    }

    private func restoreValue() {
        guard let textView = textView else { return }
        let shown = prefix + value
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        textView.animates = false
        textView.setString(shown, animated: false)
        textView.update(false)
        textView.animates = true
        textView.setSelectedRange(NSRange(location: shown.utf16.count, length: 0))
    }

    public func textViewTextDidChange(_ string: String) {
        guard !applying else { return }
        if !textMutationAllowed || (!prefix.isEmpty && !string.hasPrefix(prefix)) {
            restoreValue()
            return
        }
        let text = editable(string)
        value = text
        changed(.string(text))
        layoutSuffixView()
    }

    public func textViewTextDidChangeSelectedRange(_ range: NSRange) {
        guard !applying, !prefix.isEmpty, let textView = textView, range.location < prefix.utf16.count, !textView.inputView.hasMarkedText() else { return }
        textView.setSelectedRange(NSRange(location: textView.string().utf16.count, length: 0))
    }

    public func textViewDidPaste(_ pasteboard: NSPasteboard) -> Bool { false }

    public func maxCharactersLimit(_ textView: TGModernGrowingTextView!) -> Int32 {
        limit > 0 ? Int32(clamping: limit + prefix.utf16.count) : 10000
    }

    public func textViewDidReachedLimit(_ textView: Any) {
        guard !applying, textMutationAllowed, let view = self.textView else { return }
        let text = view.string() ?? ""
        changed(.string(editable(text)))
        if view.selectedRange().max == text.length {
            view.shake()
        }
    }

    public func textViewSize(_ textView: TGModernGrowingTextView!) -> NSSize { textView.frame.size }

    public func textViewIsTypingEnabled() -> Bool { textMutationAllowed }

    public func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        textMutationAllowed
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = secureField, !applying else { return }
        guard textMutationAllowed else {
            field.stringValue = value
            return
        }
        value = field.stringValue
        changed(.string(value))
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if textMutationAllowed { onSubmit?(secureField?.stringValue ?? "") }
        return true
    }
}

struct LoomInputFieldStyle: Equatable {
    var font: NSFont?
    var alignment: NSTextAlignment = .natural
    var background: NSColor?

    var drawsBackground: Bool {
        guard let background else { return true }
        return background.alphaComponent > 0
    }

    var paragraph: NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        return paragraph
    }
}
