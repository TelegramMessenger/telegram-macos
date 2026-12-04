import Cocoa

public final class WindowDragBlocker: NSControl {
    public override var mouseDownCanMoveWindow: Bool {
        return false
    }

    public override var acceptsFirstResponder: Bool {
        return false
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    public override func isAccessibilityElement() -> Bool {
        return false
    }

    public func cover(_ rect: NSRect?, in view: NSView) {
        if superview !== view {
            view.addSubview(self, positioned: .below, relativeTo: nil)
        }
        let target = rect ?? .zero
        if frame != target {
            frame = target
        }
    }
}
