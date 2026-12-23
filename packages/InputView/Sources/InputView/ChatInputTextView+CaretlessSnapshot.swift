import LoomCore
import Foundation
import FoundationUtils

extension ChatInputTextView {
    public func caretlessSnapshot() -> LoomPixelImage? {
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
    }
}
