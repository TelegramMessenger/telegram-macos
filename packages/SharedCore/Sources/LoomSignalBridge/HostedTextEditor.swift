import Foundation
import LoomApp; import LoomCore
import LoomUI
import PlatformServices

open class HostedTextEditor {
    public let view: any LoomPageView
    public weak var host: PlatformTextEditorHost?

    private let page: LoomApplicationPage
    private let text: LoomTextEditor
    private let contents: NSMutableAttributedString
    private var hasBegunEditing = false

    public init(_ text: LoomTextEditor, contents: NSMutableAttributedString) {
        self.text = text
        self.contents = contents
        page = LoomApplicationPage(id: "input.editor", document: Document(nodes: [Node(kind: .spacer)]), context: LoomUIContext(theme: .light, localize: { $0 }), initialState: [:], frame: .zero, trust: .app)
        view = page.platformView
        page.startSources()
        view.backgroundToken = "clear"
        text.textContainerTracksViewWidth = false
        text.alignsParagraphsByWritingDirection = true
        readCheckingOptions()
        installSharedHooks()
    }

    open func paragraphStyle(aligned alignment: PlatformTextAlignment) -> Any {
        var paragraph = PlatformParagraph()
        paragraph.alignment = alignment
        return paragraph.attribute
    }

    open func textDidChange() {}

    private static let checkingOptions: [(String, ReferenceWritableKeyPath<LoomTextEditor, Bool>)] = [
        ("ContinuousSpellCheckingEnabled", \.isContinuousSpellCheckingEnabled),
        ("GrammarCheckingEnabled", \.isGrammarCheckingEnabled),
        ("AutomaticSpellingCorrectionEnabled", \.isAutomaticSpellingCorrectionEnabled),
        ("AutomaticQuoteSubstitutionEnabled", \.isAutomaticQuoteSubstitutionEnabled),
        ("AutomaticDashSubstitutionEnabled", \.isAutomaticDashSubstitutionEnabled),
        ("AutomaticLinkDetectionEnabled", \.isAutomaticLinkDetectionEnabled),
        ("AutomaticDataDetectionEnabled", \.isAutomaticDataDetectionEnabled)
    ]

    private func readCheckingOptions() {
        let save = text.onTextCheckingSettingsChange
        text.onTextCheckingSettingsChange = nil
        for (key, path) in Self.checkingOptions {
            let isOn = UserDefaults.settings.bool(forKey: key + "TGGrowingTextView")
            if text[keyPath: path] != isOn { text[keyPath: path] = isOn }
        }
        text.onTextCheckingSettingsChange = save
    }

    func readCaretSpeed() { text.caretBlinkInterval = Platform.current.accessibility.caretBlinkInterval ?? 0.5 }

    private func installSharedHooks() {
        text.shouldChangeText = { [weak self] in self?.host?.allowsEditorChange(in: $0, replacement: $1.string) ?? true }
        text.selectionFilter = { [weak self] in self?.host?.filterEditorSelection($0, from: $1) ?? $0 }
        text.allowsInputChanges = { [weak self] in self?.host?.allowsInputContextChanges ?? true }
        text.insertionHandler = { [weak self] value, native in
            guard let host = self?.host else { return native() }
            host.insertFromInputContext(value, native: native)
        }
        text.onFocusChange = { [weak self] focused in
            guard let self else { return }
            host?.editorWillChangeResponder()
            if focused { readCaretSpeed() }
            if focused, text.onTextCheckingSettingsChange != nil { readCheckingOptions() }
            if !focused, hasBegunEditing {
                hasBegunEditing = false
                host?.editorDidFinishEditing()
            }
        }
        text.onTextChange = { [weak self] in
            guard let self else { return }
            if !hasBegunEditing, view.window?.focusTarget === view {
                hasBegunEditing = true
                host?.editorDidBeginEditing()
            }
            host?.editorTextChanged()
            textDidChange()
            NotificationCenter.default.post(name: Platform.textDidChange, object: self)
        }
        text.onSelectionChange = { [weak self] in
            guard let self else { return }
            host?.editorSelectionChanged()
            NotificationCenter.default.post(name: Platform.textSelectionDidChange, object: self)
        }
        text.onHistoryApplied = { [weak self] in self?.host?.editorHistoryApplied() }
        text.onTextCheckingSettingsChange = { [weak text] in
            guard let text else { return }
            for (key, path) in Self.checkingOptions { UserDefaults.settings.set(text[keyPath: path], forKey: key + "TGGrowingTextView") }
        }
    }

    public func routeCommand(_ name: String, native: () -> Void) -> Bool {
        guard let host else { return false }
        switch name {
        case "moveLeft:", "moveRight:": host.moveEditorCaret(native: native)
        case "copy:": host.copySelection(native: native)
        case "cut:": host.cutSelection(native: native)
        case "paste:": host.pasteSelection(native: native)
        default: return false
        }
        return true
    }

    public var string: String { text.string }
    public func attributedString() -> NSAttributedString { contents }
    public func selectedRange() -> NSRange { text.selection }
    public func setSelectedRange(_ range: NSRange) { text.select(range) }
    public func markedRange() -> NSRange { text.markedRange }
    public func setMarkedText(_ value: String, selectedRange: NSRange, replacementRange: NSRange) { text.mark(value, selecting: selectedRange, replacing: replacementRange) }
    public func unmarkText() { text.unmark() }
    public func insertText(_ value: String, replacementRange: NSRange) { text.insert(value, replacing: replacementRange) }
    public func replaceText(in range: NSRange, with value: NSAttributedString) { text.replace(range, with: value) }
    public func replaceQuietly(in range: NSRange, with value: NSAttributedString) {
        let isLocked = !text.isEditable, hooks = (text.shouldChangeText, text.allowsInputChanges, text.onTextChange, text.onSelectionChange, text.revealHandler)
        (text.shouldChangeText, text.allowsInputChanges, text.onTextChange, text.onSelectionChange, text.revealHandler) = (nil, nil, nil, nil, { _ in true })
        if isLocked { text.isEditable = true }
        text.replace(range, with: value)
        if isLocked { text.isEditable = false }
        (text.shouldChangeText, text.allowsInputChanges, text.onTextChange, text.onSelectionChange, text.revealHandler) = hooks
    }
    public func caretRect(at index: Int) -> CGRect { text.caretRect(at: index) }
    public func setAccessibilityLabel(_ label: String?) { text.setAccessibilityLabel(label) }

    public func keepTextAsTyped() {
        text.onTextCheckingSettingsChange = nil
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.alignsParagraphsByWritingDirection = false
    }

    public func hideCaret() -> (() -> Void)? {
        let width = text.caretWidth
        guard width > 0 else { return nil }
        text.caretWidth = 0
        return { [weak text] in text?.caretWidth = width }
    }

    public var allowsHistoryChanges: (() -> Bool)? {
        get { text.allowsHistoryChanges }
        set { text.allowsHistoryChanges = newValue }
    }
    public var typingAttributes: [NSAttributedString.Key: Any] {
        get { text.typingAttributes }
        set { text.typingAttributes = newValue }
    }
    public var defaultAttributes: [NSAttributedString.Key: Any] {
        get { text.defaultAttributes }
        set { text.defaultAttributes = newValue }
    }
    public var textInset: CGSize {
        get { text.textInset }
        set { text.textInset = newValue }
    }
    public var isRightToLeft: Bool {
        get { text.interfaceRightToLeft }
        set { text.interfaceRightToLeft = newValue }
    }
    public var isEditable: Bool {
        get { text.isEditable }
        set { text.isEditable = newValue }
    }

    public var alignment = PlatformTextAlignment.natural {
        didSet {
            let style = paragraphStyle(aligned: alignment)
            text.typingAttributes[.paragraphStyle] = style
            text.defaultAttributes[.paragraphStyle] = style
            if contents.length > 0 { contents.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: contents.length)) }
        }
    }
}
