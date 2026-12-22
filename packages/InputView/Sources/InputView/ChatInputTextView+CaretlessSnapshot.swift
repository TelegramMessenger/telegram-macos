import LoomCore
import Foundation
import FoundationUtils

extension ChatInputTextView {
    public func caretlessSnapshot() -> LoomPixelImage? {
        let input = inputView
        let caretColor = input.caretColor
        input.caretColor = .clear
        let restorers = input.hideInsertionIndicators()
        defer {
            restorers.values.forEach { $0() }
            input.caretColor = caretColor
        }
        scrollView.layoutSubtreeIfNeeded()
        return scrollView.snapshotBitmap(in: scrollView.bounds)?.cgImage
    }
}
