import LoomCore
import LoomUI

public final class LoomSizedLayer: LoomLayerProvider {
    public struct Content {
        let make: (CGSize) -> LoomHostLayer
        public init(_ make: @escaping (CGSize) -> LoomHostLayer) { self.make = make }
        public init() { self.init { _ in SimpleLayer() } }
        public func hosted() -> LoomSizedLayer { LoomSizedLayer(content: make) }
    }

    public let nativeContent: LoomHostLayer
    private let resize: (CGSize) -> Void

    public init(layer: LoomHostLayer, resize: @escaping (CGSize) -> Void) {
        nativeContent = layer
        self.resize = resize
    }

    public convenience init?(platformLayer: AnyObject?) {
        guard let layer = platformLayer as? LoomHostLayer else { return nil }
        self.init(layer: layer) { _ in }
    }

    public convenience init(content: @escaping (CGSize) -> LoomHostLayer) {
        let surface: LoomHostLayer = SimpleLayer()
        self.init(layer: surface) { size in
            guard size.width > 0, size.height > 0, !LoomLayerMount.hasChildren(surface) else { return }
            let child = content(size)
            child.frame = CGRect(origin: .zero, size: size)
            LoomVectorLayerTools.addSublayer(child, to: surface)
        }
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) { updateSize(size) }

    func updateSize(_ size: CGSize) {
        guard size.width.isFinite, size.height.isFinite else { return }
        if nativeContent.bounds.size != size { nativeContent.bounds = CGRect(origin: .zero, size: size) }
        resize(size)
    }
}
