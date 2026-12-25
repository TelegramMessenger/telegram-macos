import Foundation
import FoundationUtils
import LoomCore
import LoomUI

extension ChatInputTextView {
    public func caretlessSnapshot() -> LoomPixelImage? {
        #if canImport(AppKit) && !LOOM_PORTABLE
        let input = inputView
        let caretColor = input.caretColor
        input.caretColor = .clear
        let restore = input.hideCaret()
        defer {
            restore?()
            input.caretColor = caretColor
        }
        scrollView.layoutSubtreeIfNeeded()
        return scrollView.snapshotBitmap(in: scrollView.bounds)?.cgImage
        #else
        let text = textView.textStorage, whole = NSRange(location: 0, length: text.length)
        var isPlain = true
        for key in [TextInputAttributes.spoiler, TextInputAttributes.quote, TextInputAttributes.customEmoji] {
            text.enumerateAttribute(key, in: whole) { value, _, _ in isPlain = isPlain && value == nil }
        }
        guard isPlain, tokens?.ranges(in: text.string).isEmpty != false else { return nil }
        let origin = scrollView.convert(textView.textContainerOrigin, from: editorMount.view)
        return LoomRaster.text(size: scrollView.bounds.size, scale: scrollView.window?.backingScaleFactor ?? 2) { textView.layout.draw(whole, at: origin) }
        #endif
    }
}
