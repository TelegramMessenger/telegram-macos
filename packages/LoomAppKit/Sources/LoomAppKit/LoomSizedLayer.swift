import LoomCore
import LoomUI
import QuartzCore

public final class LoomSizedLayer: LoomHostedLayer {
    public struct Content {
        let make: (CGSize) -> CALayer

        public init(_ make: @escaping (CGSize) -> CALayer) { self.make = make }
        public init() { self.init { _ in SimpleLayer() } }

        public func hosted() -> LoomSizedLayer { LoomSizedLayer(content: make) }
    }

    public let layer: CALayer
    private let resize: (CGSize) -> Void

    public init(layer: CALayer, resize: @escaping (CGSize) -> Void) {
        self.layer = layer
        self.resize = resize
    }

    public convenience init?(platformLayer: AnyObject?) {
        guard let layer = platformLayer as? CALayer else { return nil }
        self.init(layer: layer) { _ in }
    }

    public convenience init(content: @escaping (CGSize) -> CALayer) {
        let surface = SimpleLayer()
        self.init(layer: surface) { size in
            guard size.width > 0, size.height > 0, surface.sublayers?.isEmpty != false else { return }
            let child = content(size)
            child.frame = CGRect(origin: .zero, size: size)
            surface.addSublayer(child)
        }
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width.isFinite, size.height.isFinite else { return }
        if layer.bounds.size != size { layer.bounds = CGRect(origin: .zero, size: size) }
        resize(size)
    }
}
