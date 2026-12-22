import Cocoa
import CoreText
import FoundationUtils
import InputDataUI
import LoomAppKit; import Colors; import ColorEquality; import InAppSettings
import TGModernGrowingTextView
import TelegramTheme
import LoomCore
import LoomUI

private final class LoomSecureFieldCell: NSSecureTextFieldCell {
    var caretColor: NSColor = .textColor

    override func setUpFieldEditorAttributes(_ text: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(text)
        (editor as? NSTextView)?.insertionPointColor = caretColor
        return editor
    }
}

private enum LoomInputFieldPolicy {
    private static let runtime: LoomRuntime = {
        guard let document = try? LoomScreenSource.bundled(id: "input.field.geometry", bundle: .module).bundledDocument() else {
            preconditionFailure("Missing bundled input field geometry")
        }
        return LoomRuntime(document: document, trust: .app)
    }()
    private static let lock = NSLock()

    private static func read(_ state: String, after event: String, _ arguments: [Value]) -> Value {
        lock.lock()
        defer { lock.unlock() }
        guard runtime.handle(event, arguments), let result = runtime.value(of: state) else {
            preconditionFailure("Missing input field policy result")
        }
        return result
    }

    struct Editing {
        let prefixLength: Int
        let showsPlaceholder: Bool
        let characterLimit: Int32
    }

    struct Edit {
        let selection: NSRange
        let textLength: Int
        let isComposing: Bool
        var isAllowed = true
        var keepsPrefix = true
    }

    static let defaultEditing = editing(secure: false, prefixLength: 0, limit: 0)

    static func editing(secure: Bool, prefixLength: Int, limit: Int) -> Editing {
        let result = read("editing", after: "configureEditing", [.bool(secure), .int(prefixLength), .int(limit)])
        guard case let .record(facts) = result, let prefixLength = facts["prefixLength"]?.asInt,
              let limit = facts["characterLimit"]?.asInt, let characterLimit = Int32(exactly: limit) else {
            preconditionFailure("Invalid input field editing policy")
        }
        return Editing(prefixLength: prefixLength, showsPlaceholder: facts["showsPlaceholder"] == .bool(true), characterLimit: characterLimit)
    }

    static func resolve(_ edit: Edit, prefixLength: Int) -> (acceptsText: Bool, caret: Int?, shakes: Bool) {
        let result = read("resolution", after: "resolveEdit", [.record([
            "start": .int(edit.selection.location), "end": .int(edit.selection.upperBound), "textLength": .int(edit.textLength),
            "composing": .bool(edit.isComposing), "allowed": .bool(edit.isAllowed), "keepsPrefix": .bool(edit.keepsPrefix)
        ]), .int(prefixLength)])
        guard case let .record(facts) = result else { preconditionFailure("Invalid input field edit policy") }
        return (facts["acceptsText"] == .bool(true), facts["caret"]?.asInt, facts["shakes"] == .bool(true))
    }

    static func frame(_ rect: CGRect, secure: Bool) -> CGRect {
        let values = read("geometry", after: "frame", [
            .double(rect.minX), .double(rect.minY), .double(rect.width), .double(rect.height), .bool(secure)
        ])
        guard let geometry = values.asList, geometry.count == 4,
              let x = geometry[0].asDouble, let y = geometry[1].asDouble,
              let width = geometry[2].asDouble, let height = geometry[3].asDouble else {
            preconditionFailure("Invalid input field frame")
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    static func measuredHeight(_ nativeHeight: CGFloat, secure: Bool, lineCap: CGFloat? = nil) -> CGFloat {
        guard let height = read("height", after: "measuredHeight", [
            .bool(secure), .double(nativeHeight), lineCap.map { .double($0) } ?? .null
        ]).asDouble else {
            preconditionFailure("Invalid input field height")
        }
        return height
    }

    static func placeholder(width: CGFloat, text: CGSize, height: CGFloat, alignment: NSTextAlignment) -> CGRect {
        let direction = alignment == .right ? "end" : alignment == .center ? "center" : "start"
        let values = read("geometry", after: "placePlaceholder", [
            .double(width), .double(height), .double(text.width), .double(text.height), .string(direction)
        ])
        guard let geometry = values.asList, geometry.count == 3,
              let x = geometry[0].asDouble, let fittedWidth = geometry[1].asDouble, let center = geometry[2].asDouble else {
            preconditionFailure("Invalid input placeholder frame")
        }
        return CGRect(x: x, y: CGFloat(fabsf(roundf(Float(center)))), width: fittedWidth, height: text.height)
    }

    static func textOrigin(height: CGFloat, inkHeight: CGFloat) -> CGPoint {
        guard let y = read("height", after: "placeText", [.double(height), .double(inkHeight)]).asDouble else {
            preconditionFailure("Invalid input text origin")
        }
        return CGPoint(x: 0, y: CGFloat(roundf(Float(y))))
    }
}

private enum LoomInputSuffix {
    static let document: Document = {
        guard let document = try? LoomScreenSource.bundled(id: "input.suffix", bundle: .module).bundledDocument() else {
            preconditionFailure("Plain input Loom document is missing")
        }
        return document
    }()
    private static let previewRuntime = LoomRuntime(document: document, trust: .app)

    static func label(_ text: String) -> LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(text, font: .normal(.text), color: theme.colors.grayText)
    }

    static func shape(_ text: String) -> LoomHostTextLayout? {
        shape(label(text))
    }

    static func shape(_ label: LoomCoreTextBackend.Label) -> LoomHostTextLayout? {
        label.layout(width: .greatestFiniteMagnitude, alignment: .natural)
    }

    static func previewOrigin(after text: CGRect, height: CGFloat, scale: CGFloat) -> CGPoint? {
        origin(after: text, height: height, scale: scale, runtime: previewRuntime)
    }

    private static func origin(after text: CGRect, height: CGFloat, scale: CGFloat, runtime: LoomRuntime) -> CGPoint? {
        runtime.handle("place", [.double(Double(text.maxX)), .double(Double(text.midY)), .double(Double(height)), .double(Double(scale))])
        guard let components = runtime.value(of: "origin")?.asList,
              let x = components.finiteDouble(at: 0), let y = components.finiteDouble(at: 1) else { return nil }
        return CGPoint(x: x, y: y)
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

final class LoomPlatformInput: LoomNativeControl {
    let view: NSView

    init(_ view: NSView) {
        self.view = view
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

public final class LoomInputControl: NSObject, LoomSecretInput, LoomMutableTextInput, TGModernGrowingDelegate, NSTextFieldDelegate {
    private let suffixTextHost = LoomHostText(limit: 1, keepsTextForRegistration: true)
    private lazy var container: LoomView = {
        let surface = LoomView(document: LoomInputSuffix.document, media: { [weak self] element, _ in
            guard let self else { return nil }
            let native = element.style.image == "secure" ? self.secureField as NSView? : self.textView as NSView?
            return native.map(LoomPlatformInput.init)
        }, trust: .app, rendersInitially: false, hostTextRegistry: suffixTextHost)
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.structuralAnimation = 0
        surface.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            surface.clipsToBounds = false
        }
        if usesHostedSuffix {
            surface.onFrameSizeChange = { [weak self] _, _ in
                self?.container.updateNow()
                self?.layoutSuffixView()
            }
            surface.onWindowChange = { [weak self] _ in self?.layoutSuffixView() }
            surface.onEmit = { [weak surface] event, _ in
                guard event == "suffixMenu", let surface, let menuEvent = surface.menuEvent else { return }
                surface.superview?.rightMouseDown(with: menuEvent)
            }
        }
        return surface
    }()
    private var textView: TGModernGrowingTextView?
    private var secureField: NSSecureTextField?
    private let changed: (Value) -> Void
    private let usesHostedSuffix: Bool
    private var secure = false
    private var editing = LoomInputFieldPolicy.defaultEditing
    private var editingInputs = (secure: false, prefixLength: 0, limit: 0)
    private var lineCap: CGFloat?
    private var allow = ""
    private var prefix = ""
    private var suffixText: LoomCoreTextBackend.Label?
    private var suffixHeight: CGFloat = 0
    private var suffixSpoken = ""
    private var suffixAccessibilityObserver: NSObjectProtocol?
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

    public convenience init(_ _: Element, changed: @escaping (Value) -> Void) {
        self.init(usesHostedSuffix: false, changed: changed)
    }

    private init(usesHostedSuffix: Bool, changed: @escaping (Value) -> Void) {
        self.usesHostedSuffix = usesHostedSuffix
        self.changed = changed
        super.init()
        if usesHostedSuffix {
            suffixAccessibilityObserver = NotificationCenter.default.addObserver(forName: Platform.accessibilityTreeChanged, object: nil, queue: .main) { [weak self] _ in
                self?.layoutSuffixView()
            }
        }
    }

    deinit {
        if let suffixAccessibilityObserver {
            NotificationCenter.default.removeObserver(suffixAccessibilityObserver)
        }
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
            let bullet = LoomTypesetter.Text("•", font: NSFont.normal((font?.pointSize ?? 15.0) + 3.22))
            let height = LoomInputFieldPolicy.measuredHeight(bullet.containerSize(width: width).height, secure: true)
            return CGSize(width: maxWidth, height: height)
        }
        let textFont = font ?? NSFont.normal(.text)
        let measured = textHeight(element.style.prefix + element.style.text, width: width, font: textFont)
        let height = LoomInputFieldPolicy.measuredHeight(measured, secure: false, lineCap: lineCap(element.style, font: textFont))
        return CGSize(width: maxWidth, height: height)
    }

    static func lineCap(_ style: ElementStyle, font: NSFont) -> CGFloat? {
        guard style.lineLimit >= 2, !style.secure else { return nil }
        return max(16, ceil(metrics(font).line * CGFloat(style.lineLimit)))
    }

    private final class LineMetrics {
        let font: NSFont
        let empty: CGFloat
        let line: CGFloat
        let advances: [CGFloat]

        init(font: NSFont) {
            self.font = font
            empty = LoomTypesetter.Text("", font: font).containerSize(width: 10000).height
            line = LoomTypesetter.Text("A", font: font).containerSize(width: 10000).height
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
            return LoomTypesetter.Text(text, font: font).containerSize(width: width).height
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
        let layout = LoomTypesetter.Text(text, font: metrics.font).containerLayout(width: width)
        guard let range = layout.lastLine, text.utf8.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return (layout.size.height, nil) }
        var lastLine = (text as NSString).substring(with: range)
        lastLine.makeContiguousUTF8()
        return (layout.size.height, lastLine)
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
        LoomInputFieldPolicy.frame(rect, secure: secure)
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
        let line = LoomCoreTextBackend.line(string, font: .normal(.text))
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
        let frame = LoomInputFieldPolicy.frame(CGRect(origin: .zero, size: size), secure: style.secure)
        let shown = style.secure ? style.text : style.prefix + style.text
        guard style.secure || !shown.isEmpty || !style.placeholder.isEmpty else { return LoomNativePreview(frame: frame, image: nil) }
        if !style.secure, hasColorGlyphs(shown.isEmpty ? style.placeholder : shown) { return nil }
        let pw = Int((frame.width * scale).rounded(.up)), ph = Int((frame.height * scale).rounded(.up))
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else { return nil }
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
            LoomCoreTextBackend.Label(style.placeholder, font: custom.font ?? NSFont.light(.text), color: placeholderColor, alignment: custom.alignment).applyPlaceholder(to: field)
            field.stringValue = style.text
            field.cell?.draw(withFrame: bounds, in: field)
            field.stringValue = ""
        } else if !shown.isEmpty {
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let label = LoomCoreTextBackend.Label(shown, font: custom.font ?? NSFont.normal(.text), color: ink, alignment: custom.alignment)
            let paragraph = LoomTextKitParagraph(label, width: bounds.width, padding: 5)
            let origin = LoomInputFieldPolicy.textOrigin(height: bounds.height, inkHeight: paragraph.size.height)
            paragraph.draw(in: ctx, at: origin)
            if usesHostedSuffix, !style.suffix.isEmpty, let layout = LoomInputSuffix.shape(style.suffix) {
                let text = paragraph.boundingRect.offsetBy(dx: origin.x, dy: origin.y)
                if let at = LoomInputSuffix.previewOrigin(after: text, height: layout.size.height, scale: scale) {
                    LoomInputSuffix.draw(layout, in: ctx, at: at, backingScale: System.backingScale)
                }
            }
        } else {
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let field = placeholderField
            let string = LoomCoreTextBackend.Label(style.placeholder, font: custom.font ?? NSFont.normal(.text), color: placeholderColor)
            string.apply(to: field)
            let rect = LoomInputFieldPolicy.placeholder(width: bounds.width, text: string.size,
                                                         height: bounds.height, alignment: custom.alignment)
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
        let inputs = (secure: style.secure, prefixLength: style.prefix.utf16.count, limit: style.limit)
        if editingInputs != inputs {
            editing = LoomInputFieldPolicy.editing(secure: inputs.secure, prefixLength: inputs.prefixLength, limit: inputs.limit)
            editingInputs = inputs
        }
        allow = style.allow
        prefix = editing.prefixLength == 0 ? "" : style.prefix
        let secret = !style.secretField.isEmpty
        isSecret = secret
        container.setAccessibilitySubrole(secret ? .secureTextField : nil)
        if !secret { value = style.text }
        let ink = loomTheme.color(element.effectiveForeground, default: "text")
        let inkColor = NSColor(cgColor: ink) ?? theme.colors.text
        let key = (ink: ink, text: loomTheme.colorOrNil(.token("text")), card: loomTheme.colorOrNil(.token("card")))
        let caret = (style.caretColor.flatMap { loomTheme.colorOrNil($0) } ?? loomTheme.colors[Self.caretColorToken]).flatMap { NSColor(cgColor: $0) }
        let link = loomTheme.colors[Self.linkColorToken].flatMap { NSColor(cgColor: $0) }
        let editingColorsChanged = fieldCaretColor != caret || fieldLinkColor != link
        fieldCaretColor = caret
        fieldLinkColor = link
        let cap = LoomInputControl.lineCap(style, font: LoomInputControl.fieldStyle(style, theme: nil).font ?? NSFont.normal(.text))
        let editorChanged = style.secure != secure || (textView == nil && secureField == nil) || (cap == nil) != (lineCap == nil)
        let previousFocus = editorChanged ? focusedSelection() : nil
        defer {
            if editorChanged {
                container.runtime.handle("configure", [.bool(secure), .bool(lineCap != nil)])
                container.updateNow()
                if let previousFocus { restoreFocus(previousFocus) }
            }
            updateSuffixView(style.suffix)
        }
        if editorChanged {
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
        let shownPlaceholder = editing.showsPlaceholder ? style.placeholder : ""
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
            write(prefix + style.text, to: textView, moveCaretToEnd: textView.window?.firstResponder === textView.inputView)
        }
    }

    private func updateSuffixView(_ text: String) {
        guard usesHostedSuffix else { return }
        let label = LoomInputSuffix.label(text)
        if suffixText != label {
            suffixText = label
            suffixSpoken = String.spokenLabel(text)
            let layout = LoomInputSuffix.shape(label)
            let spans: Value
            if let layout, !text.isEmpty {
                let generation = suffixTextHost.register("suffix", layout.withPaletteIdentity(container.theme.identity))
                spans = LoomHostText.spans(id: "suffix", generation: generation, text: text)
                suffixHeight = layout.size.height
                container.runtime.set("suffixSize", .list([.double(Double(layout.size.width)), .double(Double(suffixHeight))]))
            } else {
                suffixTextHost.unregister("suffix")
                spans = .list([])
                suffixHeight = 0
                container.runtime.set("suffixSize", .list([.int(0), .int(0)]))
            }
            container.runtime.set("spans", spans)
        }
        if suffixHeight > 0 {
            layoutSuffixView()
        } else {
            container.updateNow()
        }
    }

    private func layoutSuffixView() {
        guard suffixHeight > 0, let inputView = textView?.inputView, let manager = inputView.layoutManager,
              let textContainer = inputView.textContainer else { return }
        let range = manager.glyphRange(for: textContainer)
        let text = manager.boundingRect(forGlyphRange: range, in: textContainer).offsetBy(dx: inputView.textContainerOrigin.x, dy: inputView.textContainerOrigin.y)
        let bounds = container.convert(text, from: inputView)
        let scale = container.backingScaleFactor
        let spoken = Platform.accessibilityTreeEnabled && !container.isHiddenOrHasHiddenAncestor && container.layer.map({ sequence(first: $0, next: \.superlayer).allSatisfy { $0.opacity > 0.01 } }) != false ? suffixSpoken : ""
        container.performPresentationUpdate {
            container.runtime.set("smooth", .bool(scale == 1))
            container.runtime.set("spoken", .string(spoken))
            container.runtime.handle("place", [.double(Double(bounds.maxX)), .double(Double(bounds.midY)),
                                               .double(Double(suffixHeight)), .double(Double(scale))])
            container.updateNow()
        }
    }

    private func focusedSelection() -> NSRange? {
        guard let window = container.window else { return nil }
        let editor = secureField?.currentEditor() as? NSTextView ?? textView?.inputView
        if let editor, window.firstResponder === editor { return editor.selectedRange() }
        if let secureField, window.firstResponder === secureField {
            return NSRange(location: secureField.stringValue.utf16.count, length: 0)
        }
        return nil
    }

    private func restoreFocus(_ selection: NSRange) {
        guard let window = container.window, let responder, window.makeFirstResponder(responder),
              let editor = secureField?.currentEditor() as? NSTextView ?? textView?.inputView else { return }
        let length = editor.string.utf16.count
        let start = min(selection.location, length)
        editor.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
    }

    private var placeholderColor: NSColor {
        fieldPlaceholderColor.flatMap { NSColor(cgColor: $0) } ?? theme.colors.grayText
    }

    private func install(textColor: NSColor) {
        if secure {
            textView?.removeFromSuperview()
            textView = nil
            let field = NSSecureTextField(frame: container.bounds)
            field.cell = LoomSecureFieldCell(textCell: "")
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
            if isSecret, !value.isEmpty {
                write(prefix + value, to: textView)
            }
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
            let caretColor = fieldCaretColor ?? colors.indicatorColor
            (field.cell as? LoomSecureFieldCell)?.caretColor = caretColor
            (field.currentEditor() as? NSTextView)?.insertionPointColor = caretColor
        }
    }

    private func applyPlaceholder(_ text: String) {
        let font: NSFont = fieldStyle.font ?? (secure ? .light(.text) : .normal(.text))
        let label = LoomCoreTextBackend.Label(text, font: font, color: placeholderColor, alignment: fieldStyle.alignment)
        if let field = secureField {
            label.applyPlaceholder(to: field)
            field.setAccessibilityLabel(text.isEmpty ? nil : text)
        }
        if let textView = textView {
            textView.setPlaceholderAttributedString(label.bridged, update: false)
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
            write(prefix + text, to: textView)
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
        Platform.current.sounds.beep()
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
        guard textMutationAllowed, FastSettings.checkSendingAbility(keyCode: event.keyCode, modifierFlags: event.modifierFlags.rawValue, isKeyEvent: event.type == .keyDown || event.type == .keyUp) else { return false }
        onSubmit?(editable(textView?.string() ?? ""))
        return true
    }

    private func editable(_ string: String) -> String {
        guard !prefix.isEmpty else { return string }
        guard string.hasPrefix(prefix) else { return value }
        return String(string.dropFirst(prefix.count))
    }

    private func write(_ shown: String, to textView: TGModernGrowingTextView, moveCaretToEnd: Bool = false) {
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        textView.animates = false
        textView.setString(shown, animated: false)
        textView.update(false)
        textView.animates = true
        if moveCaretToEnd {
            textView.setSelectedRange(NSRange(location: shown.utf16.count, length: 0))
        }
    }

    private func resolve(_ textLength: Int, in textView: TGModernGrowingTextView, selection: NSRange? = nil, isAllowed: Bool = true,
                         keepsPrefix: Bool = true) -> (acceptsText: Bool, caret: Int?, shakes: Bool) {
        let edit = LoomInputFieldPolicy.Edit(selection: selection ?? textView.selectedRange(), textLength: textLength,
                                             isComposing: textView.inputView.hasMarkedText(), isAllowed: isAllowed, keepsPrefix: keepsPrefix)
        return LoomInputFieldPolicy.resolve(edit, prefixLength: editing.prefixLength)
    }

    public func textViewTextDidChange(_ string: String) {
        guard !applying, let textView else { return }
        let isAllowed = textMutationAllowed
        let acceptsText = editing.prefixLength == 0 ? isAllowed
            : resolve(string.utf16.count, in: textView, isAllowed: isAllowed, keepsPrefix: isAllowed && string.hasPrefix(prefix)).acceptsText
        guard acceptsText else {
            write(prefix + value, to: textView, moveCaretToEnd: true)
            return
        }
        let text = editable(string)
        value = text
        changed(.string(text))
        layoutSuffixView()
    }

    public func textViewTextDidChangeSelectedRange(_ range: NSRange) {
        guard !applying, editing.prefixLength > 0, let textView,
              let caret = resolve(textView.string().utf16.count, in: textView, selection: range).caret else { return }
        textView.setSelectedRange(NSRange(location: caret, length: 0))
    }

    public func textViewDidPaste(_ pasteboard: NSPasteboard) -> Bool { false }

    public func maxCharactersLimit(_ textView: TGModernGrowingTextView!) -> Int32 {
        editing.characterLimit
    }

    public func textViewDidReachedLimit(_ textView: Any) {
        guard !applying, textMutationAllowed, let view = self.textView else { return }
        let text = view.string() ?? ""
        changed(.string(editable(text)))
        if resolve(text.utf16.count, in: view).shakes {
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
}
