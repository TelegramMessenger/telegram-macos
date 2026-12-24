import Foundation; import LoomCore; import LoomUI

extension InputEditingSession {
    public var firstGlyphBaselineInEditor: NSPoint? {
        let origin = inputView.textContainerOrigin
        return layout.firstBaseline.map { NSPoint(x: origin.x + $0.x, y: origin.y + $0.y) }
    }

    public var usedTextRectInEditor: NSRect? {
        let origin = inputView.textContainerOrigin
        return layout.usedRect.offsetBy(dx: origin.x, dy: origin.y)
    }

    public func caretlessSnapshot() -> LoomPixelImage? {
        view.caretlessSnapshot()
    }
}
