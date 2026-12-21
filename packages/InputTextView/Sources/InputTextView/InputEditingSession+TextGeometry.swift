import Foundation

extension InputEditingSession {
    public var firstGlyphBaselineInEditor: NSPoint? {
        guard let layoutManager = inputView.layoutManager, layoutManager.numberOfGlyphs > 0 else { return nil }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let location = layoutManager.location(forGlyphAt: 0)
        let origin = inputView.textContainerOrigin
        return NSMakePoint(origin.x + fragment.minX + location.x, origin.y + fragment.minY + location.y)
    }

    public var usedTextRectInEditor: NSRect? {
        guard let layoutManager = inputView.layoutManager, let container = inputView.textContainer else { return nil }
        let origin = inputView.textContainerOrigin
        return layoutManager.usedRect(for: container).offsetBy(dx: origin.x, dy: origin.y)
    }

    public func caretlessSnapshot() -> CGImage? {
        view.caretlessSnapshot()
    }
}
