import AppKit

public protocol ComposerEditor: AnyObject {
    var textStorage: NSTextStorage? { get }
    var layoutManager: NSLayoutManager? { get }
    var textContainer: NSTextContainer? { get }
    var textContainerOrigin: NSPoint { get }
    var string: String { get set }
    func attributedString() -> NSAttributedString
    func selectedRange() -> NSRange
    func setSelectedRange(_ charRange: NSRange)
    var typingAttributes: [NSAttributedString.Key: Any] { get set }
    var undoManager: UndoManager? { get }

    func hasMarkedText() -> Bool
    func markedRange() -> NSRange
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange)
    func unmarkText()

    func breakUndoCoalescing()
    func replaceText(in range: NSRange, with text: NSAttributedString)
    func registerUndo(_ body: (UndoManager) -> Void)
    func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool
    func didChangeText()
    func insertText(_ string: Any, replacementRange: NSRange)
    func copy(_ sender: Any?)
    func delete(_ sender: Any?)
    func keyDown(with event: NSEvent)
    func scrollRangeToVisible(_ range: NSRange)

    var caretColor: NSColor { get set }
    var selectedTextAttributes: [NSAttributedString.Key: Any] { get set }
    var backgroundColor: NSColor { get set }
    var textColor: NSColor? { get set }
    var font: NSFont? { get set }
    var alignment: NSTextAlignment { get set }
    var needsDisplay: Bool { get set }
    var isEditable: Bool { get set }
    var isSelectable: Bool { get set }
    var appearance: NSAppearance? { get set }
    var effectiveAppearance: NSAppearance { get }
    var isFlipped: Bool { get }
    var focusRingType: NSFocusRingType { get set }
    var window: NSWindow? { get }
    var bounds: NSRect { get }
    var frame: NSRect { get }
    var visibleRect: NSRect { get }
    func setAccessibilityLabel(_ accessibilityLabel: String?)

    var isContinuousSpellCheckingEnabled: Bool { get set }
    var isAutomaticQuoteSubstitutionEnabled: Bool { get set }
    var isAutomaticDashSubstitutionEnabled: Bool { get set }
    var isAutomaticTextReplacementEnabled: Bool { get set }

    func hideInsertionIndicators() -> [ObjectIdentifier: () -> Void]
}

extension ComposerEditor {
    public func observeTextChanges(_ block: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: self, queue: .main) { _ in block() }
    }
}

extension NSTextView: ComposerEditor {
    public var caretColor: NSColor {
        get { insertionPointColor ?? .textColor }
        set { insertionPointColor = newValue }
    }

    public func replaceText(in range: NSRange, with text: NSAttributedString) {
        breakUndoCoalescing()
        if shouldChangeText(in: range, replacementString: text.string) {
            textStorage?.replaceCharacters(in: range, with: text)
            setSelectedRange(NSMakeRange(range.location + text.length, 0))
            didChangeText()
        }
        breakUndoCoalescing()
    }

    public func registerUndo(_ body: (UndoManager) -> Void) {
        guard let undoManager else { return }
        body(undoManager)
    }

    public func hideInsertionIndicators() -> [ObjectIdentifier: () -> Void] {
        guard #available(macOS 14.0, *) else { return [:] }
        var restorers: [ObjectIdentifier: () -> Void] = [:]
        for indicator in subviews where indicator is NSTextInsertionIndicator && !indicator.isHidden {
            restorers[ObjectIdentifier(indicator)] = { [weak indicator] in indicator?.isHidden = false }
            indicator.isHidden = true
        }
        return restorers
    }
}
