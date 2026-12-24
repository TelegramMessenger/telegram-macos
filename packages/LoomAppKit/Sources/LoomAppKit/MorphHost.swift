import AppKit
import LoomUI

extension MacHosts {
    func morphLayer(of host: PlatformHost) -> LoomHostLayer? { (host as? LoomHost)?.appKitView?.layer }

    func morphImage(of host: PlatformHost) -> LoomPixelImage? {
        if let control = host as? LoomInteractionView { return control.elementSnapshot }
        guard let contents = (host as? LoomHost)?.appKitView?.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    func visibleFraction(of host: PlatformHost) -> CGFloat {
        let bounds = host.bounds
        guard let view = (host as? LoomHost)?.appKitView, let window = view.window, bounds.width > 0, bounds.height > 0 else { return 0 }
        let full = view.convert(bounds, to: nil)
        var visible = full
        for ancestor in sequence(first: view, next: \.superview).dropFirst()
            where ancestor.layer?.masksToBounds == true || ancestor === window.contentView || ancestor.enclosingScrollView?.contentView === ancestor {
            visible = visible.intersection(ancestor.convert(ancestor.bounds, to: nil))
        }
        return visible.isEmpty ? 0 : visible.width * visible.height / (full.width * full.height)
    }
}
