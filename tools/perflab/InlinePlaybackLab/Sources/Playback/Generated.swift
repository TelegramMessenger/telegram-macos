import TGUIKit
import Cocoa

@inlinable public func updateInlineStickerPlayback<Layers: Collection>(_ layers: Layers, window: NSWindow?, isLite: Bool) where Layers.Element: CALayer {
    guard !layers.isEmpty else {
        return
    }
    let canPlay = !isLite && window?.isKeyWindow == true
    var previousSuperview: NSView?
    var visibleRect = NSRect.zero
    for layer in layers {
        guard let layer = layer as? InlineStickerItemLayer else {
            continue
        }
        guard canPlay, let superview = layer.superview else {
            layer.isPlayable = false
            continue
        }
        if previousSuperview !== superview {
            previousSuperview = superview
            visibleRect = superview.visibleRect
        }
        layer.isPlayable = NSIntersectsRect(layer.frame, visibleRect)
    }
}

final class ReferenceRenderer {
    var inlineStickerItemViews: [Int: SimpleLayer] = [:]
    func update(window: NSWindow?, isLite: Bool) {
        for (_, value) in inlineStickerItemViews {
            if let value = value as? InlineStickerItemLayer {
                if let superview = value.superview {
                    value.isPlayable = NSIntersectsRect(value.frame, superview.visibleRect) && window != nil && window!.isKeyWindow && !isLite
                }
            }
        }
    }
}
