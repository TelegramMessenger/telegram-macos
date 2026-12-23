import AppKit
import PlatformServices

final class LoomPluginConfirmationField: NSTextView, NSTextViewDelegate, PlatformTypedField {
    private var changed: (String) -> Void = { _ in }
    private var rule = PlatformTypedTextRule(limit: 0)

    static func make(label: String, rule: PlatformTypedTextRule, changed: @escaping (String) -> Void) -> PlatformTypedField {
        Self(label: label, rule: rule, changed: changed)
    }

    private convenience init(label: String, rule: PlatformTypedTextRule, changed: @escaping (String) -> Void) {
        self.init(frame: .zero)
        self.rule = rule
        self.changed = changed
        delegate = self
        isRichText = false; importsGraphics = false; allowsUndo = false
        isAutomaticQuoteSubstitutionEnabled = false; isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false; isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false; isContinuousSpellCheckingEnabled = false
        font = .systemFont(ofSize: 13)
        textContainerInset = NSSize(width: 7, height: 8)
        textContainer?.widthTracksTextView = true
        isHorizontallyResizable = false; isVerticallyResizable = false
        wantsLayer = true; layer?.cornerRadius = 8; layer?.masksToBounds = true
        setAccessibilityLabel(label)
        unregisterDraggedTypes()
    }

    var host: PlatformHost { self }

    var text: String {
        get { string }
        set { string = newValue }
    }

    func focus() { window?.makeFirstResponder(self) }

    func setColors(text: PlatformColor, background: PlatformColor) {
        backgroundColor = NSColor(cgColor: background.cgColor) ?? .textBackgroundColor
        textColor = NSColor(cgColor: text.cgColor) ?? .labelColor
        insertionPointColor = textColor ?? .labelColor
    }

    func textDidChange(_ notification: Notification) { changed(hasMarkedText() ? "" : string) }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        rule.allows(replacementString, replacing: affectedCharRange.length, in: string)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [] }
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func paste(_ sender: Any?) {}
    override func pasteAsPlainText(_ sender: Any?) {}
    override func pasteAsRichText(_ sender: Any?) {}
    override func copy(_ sender: Any?) {}
    override func cut(_ sender: Any?) {}
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { false }
    override func readSelection(from pboard: NSPasteboard) -> Bool { false }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { [] }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { false }
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? { nil }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(),
           ["v", "c", "x"].contains(key) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if [#selector(paste(_:)), #selector(pasteAsPlainText(_:)), #selector(pasteAsRichText(_:)),
            #selector(copy(_:)), #selector(cut(_:))].contains(item.action) { return false }
        return super.validateUserInterfaceItem(item)
    }
}
