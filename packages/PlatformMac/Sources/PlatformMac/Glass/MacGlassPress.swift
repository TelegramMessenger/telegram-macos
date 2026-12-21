import AppKit

public enum MacGlassPress {

    public struct SpringParameters {
        public var mass: CGFloat
        public var stiffness: CGFloat
        public var damping: CGFloat
        public var initialVelocity: CGFloat

        public init(mass: CGFloat, stiffness: CGFloat, damping: CGFloat, initialVelocity: CGFloat) {
            self.mass = mass
            self.stiffness = stiffness
            self.damping = damping
            self.initialVelocity = initialVelocity
        }
    }

    private static let sdfElementLayerClass: AnyClass? = NSClassFromString("CASDFElementLayer")

    static func applyCenterComposedTransform(_ target: CATransform3D, to layer: CALayer, spring: SpringParameters?) {
        let cx = layer.bounds.midX
        let cy = layer.bounds.midY
        var composed = CATransform3DMakeTranslation(-cx, -cy, 0)
        composed = CATransform3DConcat(composed, target)
        composed = CATransform3DConcat(composed, CATransform3DMakeTranslation(cx, cy, 0))

        applyTransform(composed, to: layer, spring: spring)
    }

    private static func applyTransform(_ target: CATransform3D, to layer: CALayer, spring: SpringParameters?) {
        guard let spring else {
            layer.removeAnimation(forKey: "transform")
            layer.transform = target
            return
        }
        let animation = CASpringAnimation(keyPath: "transform")
        animation.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? layer.transform)
        animation.toValue = NSValue(caTransform3D: target)
        animation.mass = spring.mass
        animation.stiffness = spring.stiffness
        animation.damping = spring.damping
        animation.initialVelocity = spring.initialVelocity
        animation.duration = animation.settlingDuration
        animation.fillMode = .both
        animation.isRemovedOnCompletion = false
        layer.transform = target
        layer.add(animation, forKey: "transform")
    }

    static func collectSDFElementLayers(in layer: CALayer, matchingWindowFrame target: NSRect, rootLayer: CALayer, tolerance: CGFloat = 1.0) -> [CALayer] {
        var result: [CALayer] = []
        guard let sdfElementLayerClass = MacGlassPress.sdfElementLayerClass else { return result }
        walk(layer) { node in
            guard object_getClass(node) == sdfElementLayerClass else { return }
            let f = node.convert(node.bounds, to: rootLayer)
            if matchesSDFFrame(f, target, tolerance: tolerance) {
                result.append(node)
            }
        }
        return result
    }

    static func matchesSDFFrame(_ frame: NSRect, _ target: NSRect, tolerance: CGFloat = 1.0) -> Bool {
        abs(frame.origin.x - target.origin.x) < tolerance &&
            abs(frame.origin.y - target.origin.y) < tolerance &&
            abs(frame.width - target.width) < tolerance &&
            abs(frame.height - target.height) < tolerance
    }

    private static func walk(_ layer: CALayer, _ visit: (CALayer) -> Void) {
        visit(layer)
        for sub in layer.sublayers ?? [] {
            walk(sub, visit)
        }
    }
}
