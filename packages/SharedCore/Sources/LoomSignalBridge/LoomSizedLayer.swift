import Foundation
import LoomCore
import LoomUI

open class LoomSizedLayer: LoomSlotLayer {
    public let nativeContent: LoomHostLayer
    private let resize: (CGSize) -> Void

    public init(_ layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) {
        (nativeContent, self.resize) = (layer, resize)
    }

    public convenience init(_ content: LayerContent) {
        let surface = SimpleLayer()
        self.init(surface) { size in
            guard size.width > 0, size.height > 0, surface.sublayers?.isEmpty != false, let child = content.make?(size) else { return }
            child.frame = CGRect(origin: .zero, size: size)
            #if os(macOS) && !LOOM_PORTABLE
            LoomVectorLayerTools.addSublayer(child, to: surface)
            #else
            (child as? SimpleLayer).map(surface.addSublayer)
            #endif
        }
    }

    public func updateSlot(_ slot: any LoomMediaSlot, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard size.width.isFinite, size.height.isFinite else { return }
        if nativeContent.bounds.size != size { nativeContent.bounds = CGRect(origin: .zero, size: size) }
        resize(size)
    }
}
