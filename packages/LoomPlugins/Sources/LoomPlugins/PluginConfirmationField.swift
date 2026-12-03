import AppKit
import LoomCore
import LoomUI

final class LoomPluginConfirmationField: NSTextView {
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

final class LoomPluginConfirmationControl: NSObject, LoomNativeControl, NSTextViewDelegate {
    let field: LoomPluginConfirmationField
    var view: NSView { field }
    private let changed: (String) -> Void

    init(label: String, changed: @escaping (String) -> Void) {
        self.changed = changed
        field = LoomPluginConfirmationField(frame: .zero)
        super.init()
        field.delegate = self
        field.isRichText = false
        field.importsGraphics = false
        field.allowsUndo = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.font = .systemFont(ofSize: 13)
        field.textContainerInset = NSSize(width: 7, height: 8)
        field.textContainer?.widthTracksTextView = true
        field.isHorizontallyResizable = false
        field.isVerticallyResizable = false
        field.wantsLayer = true
        field.layer?.cornerRadius = 8
        field.layer?.masksToBounds = true
        field.setAccessibilityLabel(label)
        field.unregisterDraggedTypes()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        field.backgroundColor = NSColor(cgColor: theme.color(nil, default: "surface")) ?? .textBackgroundColor
        field.textColor = NSColor(cgColor: theme.color(nil, default: "text")) ?? .labelColor
        field.insertionPointColor = field.textColor ?? .labelColor
    }

    func textDidChange(_ notification: Notification) {
        changed(field.hasMarkedText() ? "" : field.string)
    }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else { return false }
        return replacementString.rangeOfCharacter(from: .newlines) == nil &&
            textView.string.utf16.count - affectedCharRange.length + replacementString.utf16.count <= 512
    }
}
