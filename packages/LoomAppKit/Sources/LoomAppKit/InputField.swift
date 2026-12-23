import AppKit
import CoreText
import LoomUI
import PlatformMac
@_exported import TGModernGrowingTextView

@objc(TGPlatformInputFields)
final class MacInputFields: NSObject, PlatformInputFields {
    private let secureField = NSSecureTextField.slot()
    private let placeholderField = NSTextField.placeholder()

    func makeField(isSecure: Bool, size: CGSize, maximumHeight: CGFloat?) -> PlatformInputField {
        isSecure ? MacSecureInputField(size: size) : MacPlainInputField(size: size, maximumHeight: maximumHeight)
    }

    func drawSecureField(_ text: String, placeholder: NSAttributedString, style: PlatformInputFieldStyle, size: CGSize, in context: AnyObject) {
        let field = secureField, bounds = CGRect(origin: .zero, size: size)
        field.frame = bounds
        field.apply(style)
        field.placeholderAttributedString = placeholder
        field.stringValue = text
        draw(field, in: bounds, context)
        field.stringValue = ""
    }

    func drawPlaceholder(_ text: NSAttributedString, frame: CGRect, in context: AnyObject) {
        placeholderField.attributedStringValue = text
        placeholderField.frame = frame
        draw(placeholderField, in: CGRect(origin: .zero, size: frame.size), context)
    }

    private func draw(_ field: NSTextField, in bounds: CGRect, _ context: AnyObject) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context as! CGContext, flipped: true)
        field.cell?.draw(withFrame: bounds, in: field)
        NSGraphicsContext.current = previous
    }

    func drawLines(_ lines: [(line: AnyObject, position: CGPoint)], at origin: CGPoint, smoothsFonts: Bool, in context: AnyObject) {
        let context = context as! CGContext
        context.saveGState()
        context.translateBy(x: origin.x, y: origin.y)
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSmoothing(smoothsFonts)
        context.setShouldSmoothFonts(smoothsFonts)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for (line, position) in lines {
            context.textPosition = position
            CTLineDraw(line as! CTLine, context)
        }
        context.restoreGState()
    }

    func plainAdvances(of font: AnyObject) -> [CGFloat] {
        let font = font as! CTFont
        var characters = (UniChar(0x20)..<UniChar(0x7F)).map { $0 }
        var glyphs = [CGGlyph](repeating: 0, count: characters.count), sizes = [CGSize](repeating: .zero, count: characters.count)
        guard CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count) else { return [] }
        CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &sizes, glyphs.count)
        return sizes.map(\.width)
    }
}

private final class SecureFieldCell: NSSecureTextFieldCell {
    var caretColor = PlatformColor(NSColor.textColor)

    override func setUpFieldEditorAttributes(_ text: NSText) -> NSText {
        let editor = super.setUpFieldEditorAttributes(text)
        (editor as? NSTextView)?.insertionPointColor = caretColor.nsColor
        return editor
    }
}

private extension NSTextField {
    static func placeholder() -> Self {
        let field = self.init()
        (field.isBordered, field.drawsBackground, field.isSelectable) = (false, false, false)
        (field.isEditable, field.isEnabled, field.isContinuous) = (false, false, false)
        (field.lineBreakMode, field.maximumNumberOfLines) = (.byTruncatingTail, 0)
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.truncatesLastVisibleLine = true
        return field
    }
}

private extension NSSecureTextField {
    static func slot(frame: CGRect = .zero, cell: NSSecureTextFieldCell? = nil) -> Self {
        let field = self.init(frame: frame)
        if let cell { field.cell = cell }
        (field.isBordered, field.isBezeled, field.focusRingType) = (false, false, .none)
        (field.drawsBackground, field.isEditable, field.isSelectable) = (true, true, true)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        return field
    }

    func apply(_ style: PlatformInputFieldStyle) {
        (font, alignment) = (style.font as? NSFont, style.alignment.native)
        (drawsBackground, backgroundColor, textColor) = (style.isOpaque, style.background.nsColor, style.text.nsColor)
    }
}

private final class MacSecureInputField: NSObject, PlatformInputField, NSTextFieldDelegate {
    private let field: NSSecureTextField
    weak var host: PlatformInputFieldHost?

    init(size: CGSize) {
        field = .slot(frame: CGRect(origin: .zero, size: size), cell: SecureFieldCell(textCell: ""))
        super.init()
        field.delegate = self
    }

    private var editor: NSTextView? { field.currentEditor() as? NSTextView }
    var surface: AnyObject { field }
    var focusTarget: AnyObject { field }
    var text: String { field.stringValue }
    var selection: NSRange {
        get { editor?.selectedRange() ?? NSRange(location: text.utf16.count, length: 0) }
        set { editor?.setSelectedRange(newValue) }
    }
    var focusedSelection: NSRange? {
        guard let focused = field.window?.firstResponder, focused === field || focused === editor else { return nil }
        return focused === editor ? editor?.selectedRange() : NSRange(location: text.utf16.count, length: 0)
    }
    var isComposing: Bool { editor?.hasMarkedText() ?? false }
    var isEditable: Bool {
        get { field.isEditable }
        set { field.isEditable = newValue }
    }
    var maximumHeight: CGFloat = 0
    func inkBounds(in _: AnyObject) -> CGRect? { nil }
    func write(_ text: String, movesCaretToEnd _: Bool) { field.stringValue = text }

    func apply(_ style: PlatformInputFieldStyle) {
        field.apply(style)
        (field.cell as? SecureFieldCell)?.caretColor = style.caret
        editor?.insertionPointColor = style.caret.nsColor
    }

    func applyInk(_ style: PlatformInputFieldStyle) { field.textColor = style.text.nsColor }

    func setPlaceholder(_ text: NSAttributedString) {
        if field.placeholderAttributedString != text { field.placeholderAttributedString = text }
        field.setAccessibilityLabel(text.length == 0 ? nil : text.string)
    }

    func focus(selecting range: NSRange) {
        guard field.window?.makeFirstResponder(field) == true, let editor else { return }
        editor.setSelectedRange(range.clamped(to: editor.string.utf16.count))
    }

    func shake(selectsText: Bool, beeps: Bool) {
        field.shake(beep: beeps)
        if selectsText { field.selectText(nil) }
    }

    func remove() { field.removeFromSuperview() }

    func control(_: NSControl, textShouldBeginEditing _: NSText) -> Bool { host?.allowsFieldEditing ?? true }
    func controlTextDidChange(_: Notification) { host?.fieldTextChanged(text) }

    func control(_: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        _ = host?.submitField(nil)
        return true
    }
}

private final class MacPlainInputField: NSObject, PlatformInputField, TGModernGrowingDelegate {
    private let field: TGModernGrowingTextView
    weak var host: PlatformInputFieldHost?

    init(size: CGSize, maximumHeight: CGFloat?) {
        field = TGModernGrowingTextView(frame: CGRect(origin: .zero, size: size), unscrollable: maximumHeight == nil)
        super.init()
        self.maximumHeight = maximumHeight ?? 10000
        field.delegate = self
    }

    private var editor: NSTextView { field.inputView }
    var surface: AnyObject { field }
    var focusTarget: AnyObject { editor }
    var text: String { field.string() }
    var selection: NSRange {
        get { field.selectedRange() }
        set { field.setSelectedRange(newValue) }
    }
    var focusedSelection: NSRange? { editor.window.flatMap { $0.firstResponder === editor ? editor.selectedRange() : nil } }
    var isComposing: Bool { editor.hasMarkedText() }
    var isEditable: Bool {
        get { editor.isEditable }
        set { editor.isEditable = newValue }
    }
    var maximumHeight: CGFloat {
        get { CGFloat(field.max_height) }
        set { field.max_height = Int32(newValue) }
    }

    func inkBounds(in container: AnyObject) -> CGRect? {
        guard let manager = editor.layoutManager, let textContainer = editor.textContainer, let container = container as? LoomView else { return nil }
        let bounds = manager.boundingRect(forGlyphRange: manager.glyphRange(for: textContainer), in: textContainer)
        return editor.convert(bounds.offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y), to: container)
    }

    func write(_ text: String, movesCaretToEnd: Bool) {
        field.animates = false
        field.setString(text, animated: false)
        field.update(false)
        field.animates = true
        if movesCaretToEnd { selection = NSRange(location: text.utf16.count, length: 0) }
    }

    func apply(_ style: PlatformInputFieldStyle) {
        if let font = style.font as? NSFont { field.textFont = font }
        applyInk(style)
        field.linkColor = style.link.nsColor
        field.setBackgroundColor(style.background.nsColor)
        editor.alignment = style.alignment.native
    }

    func applyInk(_ style: PlatformInputFieldStyle) { (field.textColor, field.cursorColor) = (style.text.nsColor, style.caret.nsColor) }

    func setPlaceholder(_ text: NSAttributedString) {
        field.setPlaceholderAttributedString(text, update: false)
        editor.setAccessibilityLabel(text.length == 0 ? nil : text.string)
        field.needsDisplay = true
    }

    func focus(selecting range: NSRange) {
        guard editor.window?.makeFirstResponder(editor) == true else { return }
        editor.setSelectedRange(range.clamped(to: editor.string.utf16.count))
    }

    func shake(selectsText: Bool, beeps: Bool) {
        field.shake(beep: beeps)
        if selectsText { selection = NSRange(location: 0, length: text.utf16.count) }
    }

    func remove() { field.removeFromSuperview() }

    func textViewAllowsReplacementText(_ text: String) -> Bool { host?.allowsFieldReplacement(text) ?? true }
    func textViewHeightChanged(_: CGFloat, animated _: Bool) {}
    func textViewEnterPressed(_ event: NSEvent) -> Bool { host?.submitField(event) ?? false }
    func textViewTextDidChange(_ text: String) { host?.fieldTextChanged(text) }
    func textViewTextDidChangeSelectedRange(_ range: NSRange) { host?.fieldSelectionChanged(range) }
    func textViewDidPaste(_: NSPasteboard) -> Bool { false }
    func maxCharactersLimit(_: TGModernGrowingTextView!) -> Int32 { host?.fieldCharacterLimit ?? .max }
    func textViewDidReachedLimit(_: Any) { host?.fieldReachedLimit() }
    func textViewSize(_ view: TGModernGrowingTextView!) -> NSSize { view.frame.size }
    func textViewIsTypingEnabled() -> Bool { host?.allowsFieldEditing ?? true }
}

private extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let start = Swift.min(location, length)
        return NSRange(location: start, length: Swift.min(self.length, length - start))
    }
}
