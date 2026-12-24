import LoomCore
import Foundation
import FoundationUtils

extension ChatInputTextView {
    public func caretlessSnapshot() -> LoomPixelImage? {
        #if canImport(AppKit)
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
        return nil
        #endif
    }
}
