import AppKit
import LoomCore
import LoomAppKit; import FoundationUtils
import LoomUI

final class ComposerLoomEditor: NSObject, ComposerEditor {
    let editor: LoomTextKitEditor
    let view: LoomView
    weak var host: ChatInputTextView?

    private var passesCommandsThrough = false
    private var hasBegunEditing = false
    private var hiddenCaretWidth: CGFloat?

    var allowsSelection = true

    init(textContainer: NSTextContainer, attributes: [NSAttributedString.Key: Any]) {
        editor = LoomTextKitEditor(attributes: attributes, textContainer: textContainer)
        view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        super.init()
        view.backgroundToken = "clear"
        view.wantsLayer = true
        editor.caretBlinkInterval = Self.systemCaretBlinkInterval()
        editor.textContainerTracksViewWidth = false
        editor.acceptsTextServices = false
        editor.usesCalibratedTextDrawing = true
        editor.alignsParagraphsByWritingDirection = true
        editor.attach(to: view)
        loadTextCheckingSettings()
        installHooks()
    }

    private static func systemCaretBlinkInterval() -> TimeInterval {
        let milliseconds = UserDefaults.standard.double(forKey: "NSTextInsertionPointBlinkPeriodOn")
        return milliseconds > 0 ? milliseconds / 1000 : 0.5
    }

    private func installHooks() {
        editor.shouldChangeText = { [weak self] range, text in
            guard let host = self?.host else { return true }
            return host.allowsEditorChange(in: range, replacement: text.string)
        }
        editor.selectionFilter = { [weak self] proposed, current in
            self?.host?.filterEditorSelection(proposed, from: current) ?? proposed
        }
        editor.insertionHandler = { [weak self] value, native in
            guard let host = self?.host else { return native() }
            host.insertFromInputContext(value, native: native)
        }
        editor.allowsInputChanges = { [weak self] in
            self?.host?.allowsInputContextChanges ?? true
        }
        editor.pressHandler = { [weak self] event, _, native in
            guard let host = self?.host else { return native() }
            var handled = false
            host.handleEditorPress(event) { handled = native() }
            return handled
        }
        editor.keyHandler = { [weak self] event in
            guard let self, let host = self.host else { return false }
            return host.handleEditorKey(event) { [weak self] in
                self?.performNative(#selector(NSResponder.insertNewline(_:)), sender: nil)
            }
        }
        editor.commandHandler = { [weak self] action, sender in
            self?.handleCommand(action, sender: sender) ?? false
        }
        editor.pasteboardHandler = { [weak self] pasteboard in
            self?.host?.readEditorSelection(from: pasteboard.platformPasteboard) ?? false
        }
        editor.commandValidator = { [weak self] action in
            guard action == #selector(NSText.paste(_:)), let self, host?.delegate != nil,
                  editor.isEditable, editor.pasteboard.platformPasteboard.canReadImage else { return nil }
            return true
        }
        editor.firstMouseHandler = { [weak self] event, _ in
            self?.host?.editorAcceptsFirstMouse(event) ?? false
        }
        editor.menuConfigurator = { [weak self] menu in
            self?.host?.configureEditorMenu(menu)
        }
        editor.onFocusChange = { [weak self] focused in
            self?.focusChanged(focused)
        }
        editor.onProcessEditing = { [weak self] mask, range, _ in
            self?.host?.editorDidProcessEditing(mask, range: range)
        }
        editor.onTextChange = { [weak self] in
            self?.textChanged()
        }
        editor.onSelectionChange = { [weak self] in
            guard let self else { return }
            host?.editorSelectionChanged()
            NotificationCenter.default.post(name: NSTextView.didChangeSelectionNotification, object: self)
        }
        editor.onHistoryApplied = { [weak self] in
            self?.host?.editorHistoryApplied()
        }
        editor.onTextCheckingSettingsChange = { [weak self] in
            self?.saveTextCheckingSettings()
        }
    }

    private static let checkingOptions: [(String, ReferenceWritableKeyPath<LoomTextKitEditor, Bool>)] = [
        ("ContinuousSpellCheckingEnabled", \.isContinuousSpellCheckingEnabled),
        ("GrammarCheckingEnabled", \.isGrammarCheckingEnabled),
        ("AutomaticSpellingCorrectionEnabled", \.isAutomaticSpellingCorrectionEnabled),
        ("AutomaticQuoteSubstitutionEnabled", \.isAutomaticQuoteSubstitutionEnabled),
        ("AutomaticDashSubstitutionEnabled", \.isAutomaticDashSubstitutionEnabled),
        ("AutomaticLinkDetectionEnabled", \.isAutomaticLinkDetectionEnabled),
        ("AutomaticDataDetectionEnabled", \.isAutomaticDataDetectionEnabled)
    ]

    private func loadTextCheckingSettings() {
        for (key, path) in Self.checkingOptions {
            editor[keyPath: path] = UserDefaults.standard.bool(forKey: key + "TGGrowingTextView")
        }
    }

    private func saveTextCheckingSettings() {
        for (key, path) in Self.checkingOptions {
            UserDefaults.standard.set(editor[keyPath: path], forKey: key + "TGGrowingTextView")
        }
    }

    private func textChanged() {
        if !hasBegunEditing, editor.view?.window?.firstResponder === view {
            hasBegunEditing = true
            host?.delegate?.chatInputTextViewDidBeginEditing()
        }
        host?.editorTextChanged()
        NotificationCenter.default.post(name: NSText.didChangeNotification, object: self)
    }

    private func focusChanged(_ focused: Bool) {
        host?.editorWillChangeResponder()
        if !focused, hasBegunEditing {
            hasBegunEditing = false
            host?.delegate?.chatInputTextViewDidFinishEditing()
        }
    }

    private func handleCommand(_ action: Selector, sender: Any?) -> Bool {
        guard !passesCommandsThrough, let host else { return false }
        switch action {
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
            host.moveEditorCaret { performNative(action, sender: sender) }
        case #selector(NSText.copy(_:)):
            host.copySelection { performNative(action, sender: sender) }
        case #selector(NSText.cut(_:)):
            host.cutSelection(sender: sender) { performNative(action, sender: sender) }
        case #selector(NSText.paste(_:)):
            host.pasteSelection { performNative(action, sender: sender) }
        default:
            return false
        }
        return true
    }

    private func performNative(_ action: Selector, sender: Any?) {
        let previous = passesCommandsThrough
        passesCommandsThrough = true
        _ = editor.performCommand(action, sender: sender)
        passesCommandsThrough = previous
    }

    func registerUndo(_ body: (UndoManager) -> Void) {
        guard let undoManager = editor.undoManager else { return }
        if undoManager.isUndoing || undoManager.isRedoing {
            body(undoManager)
            return
        }
        breakUndoCoalescing()
        undoManager.beginUndoGrouping()
        body(undoManager)
        undoManager.endUndoGrouping()
    }

    var textStorage: NSTextStorage? { editor.textStorage }
    var layoutManager: NSLayoutManager? { editor.layoutManager }
    var textContainer: NSTextContainer? { editor.textContainer }
    var textContainerOrigin: NSPoint { NSPoint(x: editor.textInset.width, y: editor.textInset.height) }

    var string: String {
        get { editor.string }
        set { editor.setAttributedText(NSAttributedString(string: newValue, attributes: editor.typingAttributes)) }
    }

    func attributedString() -> NSAttributedString { editor.textStorage }
    func selectedRange() -> NSRange { editor.selection }
    func setSelectedRange(_ charRange: NSRange) { editor.select(charRange) }

    var typingAttributes: [NSAttributedString.Key: Any] {
        get { editor.typingAttributes }
        set { editor.typingAttributes = newValue }
    }

    var undoManager: UndoManager? { editor.undoManager }

    func hasMarkedText() -> Bool { editor.markedRange.location != NSNotFound }
    func markedRange() -> NSRange { editor.markedRange }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        editor.mark(Self.text(string), selecting: selectedRange, replacing: replacementRange)
    }

    func unmarkText() { editor.unmark() }

    func breakUndoCoalescing() {
        editor.breakUndoCoalescing()
    }

    func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        editor.shouldChangeText?(affectedCharRange, NSAttributedString(string: replacementString ?? "")) ?? true
    }

    func didChangeText() {
        textChanged()
    }

    func replaceText(in range: NSRange, with text: NSAttributedString) {
        editor.replace(range, with: text)
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        editor.insert(Self.text(string), replacing: replacementRange)
    }

    func copy(_ sender: Any?) { _ = editor.performCommand(#selector(NSText.copy(_:)), sender: sender) }
    func delete(_ sender: Any?) { _ = editor.performCommand(#selector(NSText.delete(_:)), sender: sender) }
    func keyDown(with event: NSEvent) { view.keyDown(with: event) }

    func scrollRangeToVisible(_ range: NSRange) {
        guard let rect = editor.rect(for: range)?.rect else { return }
        view.scrollToVisible(rect)
    }

    var caretColor: NSColor {
        get { editor.caretColor }
        set { editor.caretColor = newValue }
    }

    var selectedTextAttributes: [NSAttributedString.Key: Any] {
        get { [.backgroundColor: editor.selectionColor] }
        set { editor.selectionColor = newValue[.backgroundColor] as? NSColor ?? .clear }
    }

    var backgroundColor: NSColor {
        get { editor.backgroundColor ?? .clear }
        set { editor.backgroundColor = newValue }
    }

    var textColor: NSColor? {
        get { editor.typingAttributes[.foregroundColor] as? NSColor }
        set {
            editor.typingAttributes[.foregroundColor] = newValue
            editor.defaultAttributes[.foregroundColor] = newValue
        }
    }

    var font: NSFont? {
        get { editor.typingAttributes[.font] as? NSFont }
        set {
            editor.typingAttributes[.font] = newValue
            editor.defaultAttributes[.font] = newValue
        }
    }

    var alignment: NSTextAlignment {
        get { (editor.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.alignment ?? .natural }
        set {
            let style = ((editor.typingAttributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            style.alignment = newValue
            editor.typingAttributes[.paragraphStyle] = style
            editor.defaultAttributes[.paragraphStyle] = style
            let storage = editor.textStorage
            if storage.length > 0 {
                storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
            }
        }
    }

    var needsDisplay: Bool {
        get { view.needsDisplay }
        set { view.needsDisplay = newValue }
    }

    var isEditable: Bool {
        get { editor.isEditable }
        set { editor.isEditable = newValue }
    }

    var appearance: NSAppearance? {
        get { view.appearance }
        set { view.appearance = newValue }
    }

    var effectiveAppearance: NSAppearance { view.effectiveAppearance }
    var isFlipped: Bool { view.isFlipped }

    var focusRingType: NSFocusRingType {
        get { view.focusRingType }
        set { view.focusRingType = newValue }
    }

    var window: NSWindow? { view.window }
    var bounds: NSRect { view.bounds }
    var frame: NSRect { view.frame }
    var visibleRect: NSRect { view.visibleRect }

    func setAccessibilityLabel(_ accessibilityLabel: String?) {
        editor.setAccessibilityLabel(accessibilityLabel)
    }

    var isContinuousSpellCheckingEnabled: Bool {
        get { editor.isContinuousSpellCheckingEnabled }
        set { editor.isContinuousSpellCheckingEnabled = newValue }
    }

    var isAutomaticQuoteSubstitutionEnabled: Bool {
        get { editor.isAutomaticQuoteSubstitutionEnabled }
        set { editor.isAutomaticQuoteSubstitutionEnabled = newValue }
    }

    var isAutomaticDashSubstitutionEnabled: Bool {
        get { editor.isAutomaticDashSubstitutionEnabled }
        set { editor.isAutomaticDashSubstitutionEnabled = newValue }
    }

    var isAutomaticTextReplacementEnabled: Bool {
        get { editor.isAutomaticTextReplacementEnabled }
        set { editor.isAutomaticTextReplacementEnabled = newValue }
    }

    func hideInsertionIndicators() -> [ObjectIdentifier: () -> Void] {
        guard hiddenCaretWidth == nil else { return [:] }
        hiddenCaretWidth = editor.caretWidth
        editor.caretWidth = 0
        return [ObjectIdentifier(self): { [weak self] in
            guard let self, let width = self.hiddenCaretWidth else { return }
            self.hiddenCaretWidth = nil
            self.editor.caretWidth = width
        }]
    }

    private static func text(_ value: Any) -> String {
        (value as? String) ?? (value as? NSAttributedString)?.string ?? ""
    }
}
