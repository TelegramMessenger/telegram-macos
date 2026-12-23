import AppKit
import LoomUI

public extension PlatformHost {
    var morphLayer: LoomHostLayer? { (self as? LoomHost)?.appKitView?.layer }

    var morphImage: CGImage? {
        if let control = self as? LoomInteractionView { return control.elementSnapshot }
        guard let contents = morphLayer?.appKitLayer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    var visibleFraction: CGFloat {
        guard let view = (self as? LoomHost)?.appKitView, let window = view.window, bounds.width > 0, bounds.height > 0 else { return 0 }
        let full = view.convert(bounds, to: nil)
        var visible = full
        for ancestor in sequence(first: view, next: \.superview).dropFirst()
            where ancestor.layer?.masksToBounds == true || ancestor === window.contentView || ancestor.enclosingScrollView?.contentView === ancestor {
            visible = visible.intersection(ancestor.convert(ancestor.bounds, to: nil))
        }
        return visible.isEmpty ? 0 : visible.width * visible.height / (full.width * full.height)
    }
}
