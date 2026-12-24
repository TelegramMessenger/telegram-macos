import Foundation
import PlatformServices
import LoomCore
import LoomUI

final class LoomPlainInputField: PlatformInputField, PlatformTextEditorHost {
    private final class PlainLines: PlatformTextLineRules {
        func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) {}
        func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat { 0 }
    }
    private static let lines = PlainLines(), contentHeight: CGFloat = 100000

    weak var host: PlatformInputFieldHost?
    let editor: PlatformTextEditor
    private let scroller: PlatformTextScroller?
    private var observation: PlatformObservation?
    private var attributes: [NSAttributedString.Key: Any] = [:]
    private var writing = false
    var maximumHeight: CGFloat { didSet { layout() } }

    init(size: CGSize, maximumHeight: CGFloat?) {
        guard let editors = Platform.textEditors else { preconditionFailure("Missing platform text editor") }
        editor = editors.makeEditor(size: CGSize(width: size.width, height: Self.contentHeight), attributes: [:], rules: Self.lines)
        self.maximumHeight = maximumHeight ?? 10000
        scroller = maximumHeight == nil ? nil : editors.makeScroller()
        scroller?.content = editor.surface
        scroller?.showsBar = true
        editor.backgroundColor = .clear
        editor.host = self
        outer.frame = CGRect(origin: .zero, size: size)
        observation = outer.observeLayout { [weak self] in self?.layout() }
        layout()
    }

    private var editorView: LoomView? { editor.surface as? LoomView }
    private var isFocused: Bool { editorView.map { $0.window?.firstResponder === $0 } ?? false }
    private var outer: PlatformHost { scroller?.surface ?? editor.surface }
    var surface: AnyObject { outer }
    var focusTarget: AnyObject { editor.surface }
    var text: String { editor.string }
    var selection: NSRange {
        get { editor.selectedRange() }
        set { editor.setSelectedRange(newValue.clamped(to: text.utf16.count)) }
    }
    var focusedSelection: NSRange? { isFocused ? editor.selectedRange() : nil }
    var isComposing: Bool { editor.hasMarkedText() }
    var isEditable: Bool {
        get { editor.isEditable }
        set { editor.isEditable = newValue }
    }

    func inkBounds(in container: AnyObject) -> CGRect? {
        guard let container = container as? PlatformHost else { return nil }
        let bounds = editor.layout.rect(of: NSRange(location: 0, length: editor.attributedString().length))
        return editor.surface.rect(bounds.offsetBy(dx: editor.textInset.width, dy: editor.textInset.height), toHost: container)
    }

    func write(_ text: String, movesCaretToEnd: Bool) {
        let previous = editor.selectedRange()
        replace(with: NSAttributedString(string: text, attributes: attributes))
        selection = movesCaretToEnd ? NSRange(location: text.utf16.count, length: 0) : NSRange(location: min(previous.location, text.utf16.count), length: 0)
    }

    private func replace(with text: NSAttributedString) {
        writing = true
        editor.replaceText(in: NSRange(location: 0, length: editor.attributedString().length), with: text)
        writing = false
        if !editor.isApplyingHistory { editor.clearHistory() }
        layout()
    }

    func apply(_ style: PlatformInputFieldStyle) {
        editor.alignment = style.alignment
        attributes = [.font: style.font, .foregroundColor: style.text.ink]
        attributes[.paragraphStyle] = editor.defaultAttributes[.paragraphStyle]
        applyInk(style)
    }

    func applyInk(_ style: PlatformInputFieldStyle) {
        attributes[.foregroundColor] = style.text.ink
        editor.caretColor = style.caret
        editor.defaultAttributes = attributes
        editor.typingAttributes = attributes
        normalize()
    }

    private func normalize() {
        let storage = editor.textStorage
        guard storage.length > 0, !editor.hasMarkedText() else { return layout() }
        var run = NSRange()
        let first = storage.attributes(at: 0, effectiveRange: &run)
        let uniform = run.length == storage.length && first.count == attributes.count
            && attributes.allSatisfy { key, value in (first[key] as AnyObject?)?.isEqual(value) == true }
        if !uniform { storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length)) }
        layout()
    }

    func setPlaceholder(_ text: NSAttributedString) {
        editor.setAccessibilityLabel(text.length == 0 ? nil : text.string)
    }

    func focus(selecting range: NSRange) {
        guard let view = editorView, view.window?.makeFirstResponder(view) == true else { return }
        selection = range
    }

    func shake(selectsText: Bool, beeps: Bool) {
        (surface as? LoomHost)?.shake(beep: beeps)
        if selectsText { selection = NSRange(location: 0, length: text.utf16.count) }
    }

    func remove() { outer.removeFromSuperview() }

    private func layout() {
        let size = outer.bounds.size
        if editor.layout.size.width != size.width { editor.layout.size = CGSize(width: size.width, height: Self.contentHeight) }
        editor.layout.complete()
        let ink = editor.layout.usedRect.height
        let inset = LoomInputFieldPolicy.textOrigin(height: size.height, inkHeight: ink).y
        if editor.textInset.height != inset { editor.textInset = CGSize(width: 0, height: inset) }
        guard scroller != nil else { return }
        let content = CGRect(x: 0, y: 0, width: size.width, height: max(size.height, ink + 2))
        if editor.surface.frame != content { editor.surface.frame = content }
        if isFocused { editor.scrollRangeToVisible(editor.selectedRange()) }
    }

    func allowsEditorChange(in range: NSRange, replacement: String) -> Bool {
        writing || (host?.allowsFieldReplacement(replacement) ?? true)
    }

    func editorTextChanged() {
        guard !writing, !editor.hasMarkedText() else { return layout() }
        let storage = editor.textStorage
        let limit = Int(host?.fieldCharacterLimit ?? .max)
        if storage.length > limit {
            let selected = editor.selectedRange()
            let end = (storage.string as NSString).rangeOfComposedCharacterSequence(at: limit).location
            replace(with: storage.attributedSubstring(from: NSRange(location: 0, length: end)))
            host?.fieldTextChanged(text)
            selection = NSRange(location: min(selected.location, end), length: 0)
            host?.fieldReachedLimit()
            return
        }
        normalize()
        host?.fieldTextChanged(text)
    }

    func editorSelectionChanged() {
        guard !writing else { return }
        let range = editor.selectedRange()
        DispatchQueue.main.async { [weak self] in self?.host?.fieldSelectionChanged(range) }
    }

    func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool {
        guard host?.allowsFieldEditing ?? true else { return true }
        guard event.keyPress == 0x24 || event.keyPress == 0x4C, !editor.hasMarkedText() else { return false }
        if host?.submitField(event) != true { insertNewline() }
        return true
    }
}

private extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let start = Swift.min(location, length)
        return NSRange(location: start, length: Swift.min(self.length, length - start))
    }
}
