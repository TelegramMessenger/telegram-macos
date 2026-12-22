import Cocoa
import LoomUI

final class ShareCommentInput {
    weak var view: LoomView? {
        didSet { view?.onHostScrollWheel = { [weak self] in self?.scroll($0) == true } }
    }

    private var editor: NSTextView? {
        view?.focusedFieldId == "comment" ? view?.window?.firstResponder as? NSTextView : nil
    }

    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(selectionChanged(_:)), name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    func insertNewline() {
        editor?.insertNewlineIgnoringFieldEditor(nil)
    }

    func takesReturn(_ event: NSEvent) -> Bool {
        guard LoomView.keyName(event) == "return", event.window === view?.window, let editor else { return false }
        guard !editor.hasMarkedText() else { return event.modifierFlags.contains(.command) }
        return view?.handle("returnPressed") == true
    }

    private func scroll(_ event: NSEvent) -> Bool {
        guard let editor, let clip = editor.superview as? NSClipView, clip.documentRect.height > clip.bounds.height,
              clip.bounds.contains(clip.convert(event.locationInWindow, from: nil)) else { return false }
        let step = event.hasPreciseScrollingDeltas ? 1 : editor.font?.boundingRectForFont.height ?? 1
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: -event.scrollingDeltaY * step)).origin)
        return true
    }

    @objc private func selectionChanged(_ notification: Notification) {
        guard let editor = notification.object as? NSTextView, let field = editor.delegate as? NSTextField, let view, field.delegate === view else { return }
        let height = field.frame.height
        DispatchQueue.main.async {
            guard field.currentEditor() === editor else { return }
            view.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            view.updateNow()
            if field.frame.height != height { editor.scrollRangeToVisible(editor.selectedRange()) }
        }
    }
}
