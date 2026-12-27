import Foundation
import FoundationUtils
import InputDataUI
import PlatformServices; import Colors; import InAppSettings
import TelegramTheme
import LoomCore
import LoomUI

enum LoomInputFieldPolicy {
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

    static func placeholder(width: CGFloat, text: CGSize, height: CGFloat, alignment: PlatformTextAlignment) -> CGRect {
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
        LoomCoreTextBackend.Label(text, font: .normal(.text), color: theme.colors.grayText.cgColor)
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
}

final class LoomPlatformInput: LoomHostProvider {
    let nativeHost: LoomHost

    init(_ host: LoomHost) {
        nativeHost = host
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

public final class LoomInputControl: LoomSecretInput, LoomMutableTextInput, LoomHostProvider, LoomFocusProvider, PlatformInputFieldHost {
    private let suffixTextHost = LoomHostText(limit: 2, keepsTextForRegistration: true)
    private lazy var container: LoomView = {
        let surface = LoomView(document: LoomInputSuffix.document, media: { [weak self] element, _ in
            guard let self, secure == (element.style.image == "secure") else { return nil }
            return (native?.surface as? LoomHost).map(LoomPlatformInput.init)
        }, trust: .app, rendersInitially: false, hostTextRegistry: suffixTextHost)
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.structuralAnimation = 0
        surface.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            surface.clipsToBounds = false
        }
        surface.onFrameSizeChange = { [weak self] _, _ in
            self?.container.updateNow()
            self?.layoutSuffixView()
            self?.layoutPlaceholder()
        }
        if usesHostedSuffix {
            surface.onWindowChange = { [weak self] _ in self?.layoutSuffixView() }
            surface.onEmit = { [weak surface] event, _ in
                guard event == "suffixMenu", let surface, let menuEvent = surface.menuEvent else { return }
                surface.superview?.rightMouseDown(with: menuEvent)
            }
        }
        return surface
    }()
    private static let fields = Platform.inputFields
    private(set) var native: PlatformInputField?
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
    private(set) var placeholderLabel: LoomCoreTextBackend.Label?
    private var placedPlaceholder: CGRect?
    private var fieldPlaceholderColor: LoomColor?
    static let placeholderColorToken = "fieldPlaceholder"
    private static let placeholderCellInset: CGFloat = 2
    static let caretColorToken = "fieldCaret"

    private var paletteKey: (ink: LoomColor, text: LoomColor?, card: LoomColor?)?
    private var fieldCaretColor: PlatformColor?
    private var fieldStyle = LoomInputFieldStyle()
    private var applying = false
    private var isSecret = false
    private var isLocked = false

    public var onSubmit: ((String) -> Void)?
    public var allowsTextMutation: (() -> Bool)?

    private var textMutationAllowed: Bool { allowsTextMutation?() ?? !isLocked }

    public var nativeHost: LoomHost { container }

    public var focusTarget: LoomFocusTarget? { native?.focusTarget as? LoomFocusTarget }

    private static func hostsSuffix(_ element: Element) -> Bool { element.style.id == "bot_username" }

    public convenience init(_ element: Element, changed: @escaping (Value) -> Void) {
        self.init(usesHostedSuffix: Self.hostsSuffix(element), changed: changed)
    }

    private init(usesHostedSuffix: Bool, changed: @escaping (Value) -> Void) {
        self.usesHostedSuffix = usesHostedSuffix
        self.changed = changed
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

    public static func measure(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        guard maxWidth.isFinite else { return nil }
        let width = maxWidth + 2
        let font = fieldStyle(element.style, theme: nil).font
        if element.style.secure {
            let bullet = LoomTypesetter.Text("•", font: LoomFont.normal((font?.pointSize ?? 15.0) + 3.22))
            let height = LoomInputFieldPolicy.measuredHeight(bullet.containerSize(width: width).height, secure: true)
            return CGSize(width: maxWidth, height: height)
        }
        let textFont = font ?? LoomFont.normal(.text)
        let measured = textHeight(element.style.prefix + element.style.text, width: width, font: textFont)
        let height = LoomInputFieldPolicy.measuredHeight(measured, secure: false, lineCap: lineCap(element.style, font: textFont))
        return CGSize(width: maxWidth, height: height)
    }

    static func lineCap(_ style: ElementStyle, font: LoomFont) -> CGFloat? {
        guard style.lineLimit >= 2, !style.secure else { return nil }
        return max(16, ceil(metrics(font).line * CGFloat(style.lineLimit)))
    }

    private final class LineMetrics {
        let font: LoomFont
        let empty: CGFloat
        let line: CGFloat
        let advances: [CGFloat]

        init(font: LoomFont) {
            self.font = font
            empty = LoomTypesetter.Text("", font: font).containerSize(width: 10000).height
            line = LoomTypesetter.Text("A", font: font).containerSize(width: 10000).height
            advances = LoomInputControl.fields?.plainAdvances(of: font) ?? []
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

    private static func metrics(_ font: LoomFont) -> LineMetrics {
        if Thread.isMainThread, let metrics = lineMetrics, metrics.font == font { return metrics }
        let metrics = LineMetrics(font: font)
        if Thread.isMainThread { lineMetrics = metrics }
        return metrics
    }

    private struct MeasuredText {
        let text: String
        let width: CGFloat
        let font: LoomFont
        let height: CGFloat
        let lastLine: String?
    }

    private static var measuredTexts: [MeasuredText] = []
    private static let measuredTextsLimit = 16

    static func textHeight(_ text: String, width: CGFloat, font: LoomFont) -> CGFloat {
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

    private static func appendedHeight(_ text: String, width: CGFloat, font: LoomFont, metrics: LineMetrics) -> CGFloat? {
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

    private static func fontWeight(_ name: String?) -> LoomFontWeight {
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
            result.font = LoomFont.systemFont(ofSize: size, weight: fontWeight(style.font.weight))
        }
        switch style.textAlign {
        case .center: result.alignment = .center
        case .end: result.alignment = .right
        default: result.alignment = .natural
        }
        if let background = style.background, let loomTheme {
            result.background = PlatformColor(loomTheme.color(background, default: "card"))
        }
        return result
    }

    public func frame(for rect: CGRect) -> CGRect {
        LoomInputFieldPolicy.frame(rect, secure: secure)
    }

    private static func label(_ text: String, font: LoomFont, color: PlatformColor, alignment: PlatformTextAlignment) -> LoomCoreTextBackend.Label {
        switch alignment {
        case .center: return .init(text, font: font, color: color.cgColor, alignment: .center)
        case .right: return .init(text, font: font, color: color.cgColor, alignment: .right)
        default: return .init(text, font: font, color: color.cgColor, alignment: .natural)
        }
    }

    static func hasColorGlyphs(_ string: String) -> Bool {
        guard string.unicodeScalars.contains(where: { $0.value > 0xFF && $0.properties.isEmoji }) else { return false }
        return LoomCoreTextBackend.line(string, font: .normal(.text)).runs.contains { LoomFont.attribute($0.attributes[.font])?.hasColorGlyphs == true }
    }

    public static func preview(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme) -> LoomNativePreview? {
        preview(element, size: size, scale: scale, theme: loomTheme, usesHostedSuffix: hostsSuffix(element))
    }

    private static func preview(_ element: Element, size: CGSize, scale: CGFloat, theme loomTheme: LoomTheme, usesHostedSuffix: Bool) -> LoomNativePreview? {
        let style = element.style
        let frame = LoomInputFieldPolicy.frame(CGRect(origin: .zero, size: size), secure: style.secure)
        let shown = style.secure ? style.text : style.prefix + style.text
        if !style.secretField.isEmpty || !style.secure && hasColorGlyphs(shown.isEmpty ? style.placeholder : shown) { return nil }
        guard style.secure || !shown.isEmpty || !style.placeholder.isEmpty else { return LoomNativePreview(frame: frame, image: nil) }
        let pw = Int((frame.width * scale).rounded(.up)), ph = Int((frame.height * scale).rounded(.up))
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        let colors = theme.colors
        let ink = PlatformColor(loomTheme.color(element.effectiveForeground, default: "text"))
        let placeholderColor = loomTheme.colors[placeholderColorToken].map { PlatformColor($0) } ?? colors.grayText
        let bounds = CGRect(origin: .zero, size: frame.size)
        let custom = fieldStyle(style, theme: loomTheme)
        if style.secure {
            guard let fields else { return nil }
            let placeholder = label(style.placeholder, font: custom.font ?? LoomFont.light(.text), color: placeholderColor, alignment: custom.alignment)
            fields.drawSecureField(style.text, placeholder: placeholder.bridged, style: .init(font: custom.font ?? .normal(13), alignment: custom.alignment, background: custom.background ?? colors.background, isOpaque: custom.drawsBackground, text: ink, caret: ink),
                                   size: bounds.size, in: ctx)
        } else if !shown.isEmpty {
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let label = Self.label(shown, font: custom.font ?? LoomFont.normal(.text), color: ink, alignment: custom.alignment)
            let paragraph = LoomTextKitParagraph(label, width: bounds.width, padding: 5)
            let origin = LoomInputFieldPolicy.textOrigin(height: bounds.height, inkHeight: paragraph.size.height)
            paragraph.draw(in: ctx, at: origin)
            if usesHostedSuffix, !style.suffix.isEmpty, let layout = LoomInputSuffix.shape(style.suffix) {
                guard let fields else { return nil }
                let text = paragraph.boundingRect.offsetBy(dx: origin.x, dy: origin.y)
                if let at = LoomInputSuffix.previewOrigin(after: text, height: layout.size.height, scale: scale) {
                    fields.drawLines(zip(layout.lines, layout.origins).map { ($0, $1) }, at: at, smoothsFonts: System.backingScale == 1, in: ctx)
                }
            }
        } else {
            guard let fields else { return nil }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldSmoothFonts(false)
            ctx.setAllowsFontSmoothing(false)
            let string = LoomCoreTextBackend.Label(style.placeholder, font: custom.font ?? LoomFont.normal(.text), color: placeholderColor.cgColor)
            let rect = LoomInputFieldPolicy.placeholder(width: bounds.width, text: string.size,
                                                         height: bounds.height, alignment: custom.alignment)
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.minY)
            fields.drawPlaceholder(string.bridged, frame: rect, in: ctx)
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
        isLocked = secret && style.disabled
        container.setAccessibilitySubrole(secret ? .secureTextField : nil)
        if !secret { value = style.text }
        let ink = loomTheme.color(element.effectiveForeground, default: "text")
        let inkColor = PlatformColor(ink)
        let key = (ink: ink, text: loomTheme.colorOrNil(.token("text")), card: loomTheme.colorOrNil(.token("card")))
        let caret = (style.caretColor.flatMap { loomTheme.colorOrNil($0) } ?? loomTheme.colors[Self.caretColorToken]).map { PlatformColor($0) }
        let editingColorsChanged = fieldCaretColor != caret
        fieldCaretColor = caret
        let cap = LoomInputControl.lineCap(style, font: LoomInputControl.fieldStyle(style, theme: nil).font ?? LoomFont.normal(.text))
        let editorChanged = style.secure != secure || native == nil || (cap == nil) != (lineCap == nil)
        let previousFocus = editorChanged ? native?.focusedSelection : nil
        defer {
            if editorChanged {
                container.runtime.handle("configure", [.bool(secure), .bool(lineCap != nil)])
                container.updateNow()
                if let previousFocus { native?.focus(selecting: previousFocus) }
            }
            updateSuffixView(style.suffix)
            layoutPlaceholder()
        }
        if editorChanged {
            secure = style.secure
            lineCap = cap
            paletteKey = key
            install(textColor: inkColor)
            placeholder = nil
        } else if cap != lineCap {
            lineCap = cap
            if let cap { native?.maximumHeight = max(34, cap + 2) }
        }
        if secret || allowsTextMutation != nil {
            native?.isEditable = textMutationAllowed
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
        guard !secret, let native, native.text != prefix + style.text else { return }
        write(prefix + style.text, to: native, moveCaretToEnd: !secure && native.focusedSelection != nil)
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
        guard suffixHeight > 0, let bounds = native?.inkBounds(in: container) else { return }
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

    private var placeholderColor: PlatformColor {
        fieldPlaceholderColor.map { PlatformColor($0) } ?? theme.colors.grayText
    }

    private func install(textColor: PlatformColor) {
        native?.remove()
        let field: PlatformInputField? = secure ? Self.fields?.makeSecureField(size: container.bounds.size)
            : LoomPlainInputField(size: container.bounds.size, maximumHeight: lineCap.map { max(34, $0 + 2) })
        field?.host = self
        native = field
        applyColors(textColor: textColor)
        if isSecret, !value.isEmpty, let field { write(prefix + value, to: field) }
    }

    private func nativeStyle(textColor: PlatformColor) -> PlatformInputFieldStyle {
        let colors = theme.colors
        return .init(font: fieldStyle.font ?? .normal(secure ? 13 : .text), alignment: fieldStyle.alignment, background: fieldStyle.background ?? colors.background,
                     isOpaque: fieldStyle.drawsBackground, text: textColor, caret: fieldCaretColor ?? colors.indicatorColor)
    }

    private func applyTextColor(_ textColor: PlatformColor) {
        whileApplying { native?.applyInk(nativeStyle(textColor: textColor)) }
    }

    private func applyColors(textColor: PlatformColor) {
        whileApplying { native?.apply(nativeStyle(textColor: textColor)) }
    }

    private func whileApplying(_ body: () -> Void) {
        let wasApplying = applying
        applying = true
        body()
        applying = wasApplying
    }

    private func applyPlaceholder(_ text: String) {
        let font: LoomFont = fieldStyle.font ?? (secure ? .light(.text) : .normal(.text))
        let label = Self.label(text, font: font, color: placeholderColor, alignment: fieldStyle.alignment)
        native?.setPlaceholder(label.bridged)
        placeholderLabel = secure || text.isEmpty ? nil : label
        placedPlaceholder = nil
        layoutPlaceholder()
    }

    private func layoutPlaceholder() {
        guard let label = placeholderLabel, let native, let field = native.surface as? LoomHost else {
            if placedPlaceholder != nil || container.runtime.value(of: "placeholderShown") == .bool(true) {
                placedPlaceholder = nil
                suffixTextHost.unregister("placeholder")
                container.runtime.set("placeholderShown", .bool(false))
                container.updateNow()
            }
            return
        }
        let frame = field.frame
        let rect = LoomInputFieldPolicy.placeholder(width: frame.width, text: label.size, height: frame.height, alignment: fieldStyle.alignment)
        let shown = native.text.isEmpty && !native.isComposing
        let placed = CGRect(x: frame.minX + rect.minX + Self.placeholderCellInset, y: frame.minY + rect.minY, width: rect.width, height: rect.height)
        guard placedPlaceholder != placed || container.runtime.value(of: "placeholderShown") != .bool(shown) else { return }
        container.performPresentationUpdate {
            if placedPlaceholder?.width != placed.width, let layout = label.layout(width: placed.width, lineLimit: 1, alignment: .natural) {
                let generation = suffixTextHost.register("placeholder", layout.withPaletteIdentity(container.theme.identity))
                container.runtime.set("placeholderSpans", LoomHostText.spans(id: "placeholder", generation: generation, text: label.string))
            }
            placedPlaceholder = placed
            container.runtime.set("smooth", .bool(container.backingScaleFactor == 1))
            container.runtime.set("placeholderFrame", .list([placed.minX, placed.minY, placed.width, placed.height].map { .double(Double($0)) }))
            container.runtime.set("placeholderShown", .bool(shown))
            container.updateNow()
        }
    }

    public var secretText: String { editable(native?.text ?? "") }

    public func setSecretText(_ text: String) {
        value = text
        if let native { write(prefix + text, to: native) }
    }

    public func submitSecretText() {
        guard textMutationAllowed else { return }
        onSubmit?(secretText)
    }

    public func shake() {
        native?.shake(selectsText: true, beeps: false)
        Platform.current.sounds.beep()
    }

    public func shake(silent: Bool) {
        guard silent else { return shake() }
        native?.shake(selectsText: false, beeps: false)
    }

    public var allowsFieldEditing: Bool { textMutationAllowed }

    public var fieldCharacterLimit: Int32 { editing.characterLimit }

    public func allowsFieldReplacement(_ text: String) -> Bool {
        applying || (textMutationAllowed && LoomTextFilter.allows(allow, text))
    }

    public func submitField(_ event: PlatformInputEvent?) -> Bool {
        guard textMutationAllowed, event.map({ FastSettings.checkSendingAbility(for: $0) }) ?? true else { return false }
        onSubmit?(editable(native?.text ?? ""))
        return true
    }

    private func editable(_ string: String) -> String {
        guard !secure, !prefix.isEmpty else { return string }
        guard string.hasPrefix(prefix) else { return value }
        return String(string.dropFirst(prefix.count))
    }

    private func write(_ shown: String, to field: PlatformInputField, moveCaretToEnd: Bool = false) {
        whileApplying { field.write(shown, movesCaretToEnd: moveCaretToEnd) }
    }

    private func resolve(_ textLength: Int, in field: PlatformInputField, selection: NSRange? = nil, isAllowed: Bool = true,
                         keepsPrefix: Bool = true) -> (acceptsText: Bool, caret: Int?, shakes: Bool) {
        let edit = LoomInputFieldPolicy.Edit(selection: selection ?? field.selection, textLength: textLength,
                                             isComposing: field.isComposing, isAllowed: isAllowed, keepsPrefix: keepsPrefix)
        return LoomInputFieldPolicy.resolve(edit, prefixLength: editing.prefixLength)
    }

    public func fieldTextChanged(_ string: String) {
        defer { layoutPlaceholder() }
        guard !applying, let native else { return }
        let isAllowed = textMutationAllowed
        let acceptsText = editing.prefixLength == 0 ? isAllowed
            : resolve(string.utf16.count, in: native, isAllowed: isAllowed, keepsPrefix: isAllowed && string.hasPrefix(prefix)).acceptsText
        guard acceptsText else {
            write(prefix + value, to: native, moveCaretToEnd: true)
            return
        }
        let text = editable(string)
        value = text
        changed(.string(text))
        layoutSuffixView()
    }

    public func fieldSelectionChanged(_ range: NSRange) {
        layoutPlaceholder()
        guard !applying, editing.prefixLength > 0, let native,
              let caret = resolve(native.text.utf16.count, in: native, selection: range).caret else { return }
        native.selection = NSRange(location: caret, length: 0)
    }

    public func fieldReachedLimit() {
        guard !applying, textMutationAllowed, let native else { return }
        let text = native.text
        changed(.string(editable(text)))
        if resolve(text.utf16.count, in: native).shakes { native.shake(selectsText: false, beeps: true) }
    }
}

struct LoomInputFieldStyle: Equatable {
    var font: LoomFont?
    var alignment: PlatformTextAlignment = .natural
    var background: PlatformColor?

    var drawsBackground: Bool {
        guard let background else { return true }
        return background.alphaComponent > 0
    }
}
