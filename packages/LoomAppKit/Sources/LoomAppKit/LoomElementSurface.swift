import LoomCore
import LoomUI
import QuartzCore

public extension LoomRevealIcon {
    static func bitmap(
        size: CGSize,
        verticalOffset: CGFloat,
        flipped: Bool,
        setPlaying: @escaping (Bool, @escaping (CGImage?) -> Void) -> Void
    ) -> LoomRevealIcon {
        let layer = CALayer()
        layer.frame = CGRect(origin: .zero, size: size)
        layer.contentsGravity = .resize
        layer.actions = ["contents": NSNull()]
        if flipped { layer.setAffineTransform(CGAffineTransform(scaleX: 1, y: -1)) }
        let apply: (CGImage?) -> Void = { [weak layer] image in layer?.contents = image }
        setPlaying(false, apply)
        return LoomRevealIcon(layer: layer, size: size, verticalOffset: verticalOffset) { setPlaying($0, apply) }
    }
}

public final class LoomElementBacking {
    private struct Entry {
        weak var element: Element?
        let layer: CALayer
    }

    private let layer: CALayer?
    private let entries: [Entry]

    public init?(element: Element) {
        let layer = element.renderObject as? CALayer
        var entries: [Entry] = []
        func collect(_ element: Element) {
            if let layer = element.renderObject as? CALayer {
                entries.append(Entry(element: element, layer: layer))
            } else {
                for child in element.children where element.hostsChosenAlternative(child) && !child.style.hidden { collect(child) }
            }
        }
        collect(element)
        guard !entries.isEmpty else { return nil }
        self.layer = layer
        self.entries = entries
    }

    public func isAttached(to element: Element, in view: LoomView) -> Bool {
        guard element.renderObject === layer else { return false }
        for entry in entries {
            guard let content = entry.element, content.renderObject === entry.layer, content.rendered else { return false }
            var ancestor: Element? = content
            while let node = ancestor, node !== element { ancestor = node.parent }
            guard ancestor === element else { return false }
            var parent: CALayer? = entry.layer
            while let node = parent, node !== view.contentLayer { parent = node.superlayer }
            guard parent === view.contentLayer else { return false }
        }
        return !entries.isEmpty
    }

    public func snapshot(frame: CGRect, in view: LoomView, scale: CGFloat? = nil) -> CGImage? {
        let bounds = layer?.bounds ?? CGRect(origin: .zero, size: frame.size)
        let scale = scale ?? max(1, view.window?.backingScaleFactor ?? entries.first?.layer.contentsScale ?? 1)
        guard scale.isFinite, scale > 0, bounds.width * scale <= 8192, bounds.height * scale <= 8192, bounds.width * bounds.height * scale * scale <= 16_777_216 else { return nil }
        if let layer {
            let flipped = layer.contentsAreFlipped() || layer.isGeometryFlipped || layer.superlayer?.contentsAreFlipped() == true
            return LoomRaster.image(in: bounds, scale: scale, flipped: flipped) { layer.render(in: $0) }
        }
        let parts = entries.compactMap { entry in entry.element.map { (entry.layer, view.renderedFrame($0)) } }
        guard parts.count == entries.count else { return nil }
        return LoomRaster.image(in: frame, scale: scale) { context in
            for (layer, child) in parts {
                context.saveGState()
                context.translateBy(x: child.minX - layer.bounds.minX, y: child.minY - layer.bounds.minY)
                layer.render(in: context)
                context.restoreGState()
            }
        }
    }

    public func hide(key: String) {
        LoomLayerConceal.hide(entries.map(\.layer), key: key)
    }

    public func show(key: String) {
        LoomLayerConceal.show(entries.map(\.layer), key: key)
    }
}
