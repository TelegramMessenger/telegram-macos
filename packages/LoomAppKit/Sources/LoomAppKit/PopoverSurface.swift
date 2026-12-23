import AppKit

public final class PopoverSurface {
    public enum Motion { case classic, reveal, bottomRight }

    private static let keys = ["popoverOpacity", "popoverPosition", "popoverScale", "popoverBounds", "popoverX", "popoverWidth"]
    private let host: LoomHost
    private let shadow = LoomMenuShadowLayer(radius: 4, opacity: 0.3)
    private let tinted: Bool
    private let restore: () -> Void
    private var layer: CALayer? { host.appKitView?.layer }

    public init(_ host: LoomHost, in parent: LoomHost, frame: CGRect, corner: CGFloat, background: CGColor) {
        self.host = host
        let view = host.appKitView, oldFrame = host.frame, autoresizing = view?.autoresizingMask ?? []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        view?.autoresizingMask = []
        host.frame = frame
        if let view { parent.appKitView?.addSubview(view) }
        let layer = view?.layer
        let (radius, clips, color) = (layer?.cornerRadius ?? 0, layer?.masksToBounds ?? false, layer?.backgroundColor)
        tinted = color == nil || color?.alpha == 0
        restore = {
            layer?.cornerRadius = radius
            layer?.masksToBounds = clips
            layer?.backgroundColor = color
            view?.autoresizingMask = autoresizing
            host.frame = oldFrame
        }
        layer?.masksToBounds = true
        tint(background)
        layer?.superlayer?.insertSublayer(shadow, below: layer)
        move(to: frame, corner: corner)
    }

    public func move(to frame: CGRect, corner: CGFloat) {
        host.frame = frame
        layer?.cornerRadius = corner
        shadow.update(shape: CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil), in: frame)
    }

    public func tint(_ background: CGColor) {
        if tinted { layer?.backgroundColor = background }
    }

    public func appear(_ motion: Motion, from source: CGRect, of owner: LoomHost, completion: @escaping (Bool) -> Void) {
        guard let view = host.appKitView, let owner = owner.appKitView, let layer, let parent = view.superview else { return completion(true) }
        let (frame, size) = (view.frame, view.frame.size)
        if motion == .bottomRight {
            let reveal: (Double) -> LoomCurve = { .timed(.bezier(0, 0.55, 0.45, 1), duration: $0, delay: 0) }
            let (w, h) = (size.width * 0.5, size.height * 0.7)
            layer.apply(reveal(0.12), keyPath: "bounds", from: CGRect(x: w, y: 0, width: -w, height: 0), to: CGRect.zero, key: "popoverWidth", additive: true)
            layer.apply(reveal(0.18), keyPath: "bounds", from: CGRect(x: 0, y: layer.isGeometryFlipped ? h : 0, width: 0, height: -h), to: CGRect.zero, key: "popoverBounds", additive: true)
            layer.apply(reveal(0.12), keyPath: "position", from: CGPoint(x: w * (1 - layer.anchorPoint.x), y: 0), to: CGPoint.zero, key: "popoverX", additive: true)
            layer.apply(reveal(0.18), keyPath: "position", from: CGPoint(x: 0, y: h * ((parent.isFlipped ? 1 : 0) - layer.anchorPoint.y)), to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(reveal(0.06), keyPath: "opacity", from: 0, to: 1, key: "popoverOpacity")
            shadow.apply(reveal(0.2), keyPath: "opacity", from: 0, to: 1, completion: completion)
            return
        }
        let sourceRect = owner.convert(source, to: parent)
        let spring = LoomCurve.spring(response: motion == .reveal ? 0.25 : 0.4, bounce: 0)
        let fade = LoomCurve.timed(.named("easeOut"), duration: 0.2, delay: 0)
        shadow.apply(fade, keyPath: "opacity", from: 0, to: 1)
        let base = CGPoint(x: frame.minX + size.width * layer.anchorPoint.x, y: frame.minY + size.height * layer.anchorPoint.y)
        if motion == .reveal {
            let anchor = CGPoint(x: sourceRect.minX + sourceRect.width * layer.anchorPoint.x - base.x, y: sourceRect.minY + sourceRect.height * layer.anchorPoint.y - base.y)
            layer.apply(spring, keyPath: "position", from: anchor, to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(spring, keyPath: "bounds", from: owner.convert(source, to: view), to: layer.bounds, key: "popoverBounds", completion: completion)
        } else {
            let anchor = CGPoint(x: sourceRect.midX - base.x - size.width * 0.1 * (0.5 - layer.anchorPoint.x), y: sourceRect.midY - base.y - size.height * 0.1 * (0.5 - layer.anchorPoint.y))
            layer.apply(spring, keyPath: "position", from: anchor, to: CGPoint.zero, key: "popoverPosition", additive: true)
            layer.apply(spring, keyPath: "transform.scale", from: 0.1, to: 1, key: "popoverScale")
            shadow.apply(spring, keyPath: "transform.scale", from: 0.1, to: 1)
            shadow.apply(spring, keyPath: "position", from: CGPoint(x: sourceRect.midX - frame.midX, y: sourceRect.midY - frame.midY), to: CGPoint.zero, additive: true)
            layer.apply(fade, keyPath: "opacity", from: 0, to: 1, key: "popoverOpacity", completion: completion)
        }
    }

    public func fade(completion: @escaping () -> Void) {
        guard let layer else { return completion() }
        let curve = LoomCurve.timed(.named("easeOut"), duration: 0.15, delay: 0)
        let opacity = layer.presentation()?.opacity ?? 1
        shadow.apply(curve, keyPath: "opacity", from: opacity, to: 0, removeOnCompletion: false)
        layer.apply(curve, keyPath: "opacity", from: opacity, to: 0, key: "popoverOpacity", removeOnCompletion: false) { _ in completion() }
    }

    public func remove() {
        Self.keys.forEach { layer?.removeAnimation(forKey: $0) }
        shadow.removeFromSuperlayer()
        host.appKitView?.removeFromSuperview()
        restore()
    }
}
