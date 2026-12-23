import SceneKit
import LoomUI

public final class LoomSceneDriver: NSObject, SCNSceneRendererDelegate {
    public enum Drag {
        case began, moved(CGPoint), ended(CGFloat), cancelled
    }

    private let lock = NSLock()
    private var ready: (() -> Void)?
    private let tap: (CGFloat, CGFloat, CGFloat) -> Void
    private let drag: (Drag, () -> Void) -> Void

    public init(view: SCNView, ready: @escaping () -> Void, tap: @escaping (CGFloat, CGFloat, CGFloat) -> Void,
                drag: @escaping (Drag, () -> Void) -> Void) {
        self.ready = ready
        self.tap = tap
        self.drag = drag
        super.init()
        view.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(pan(_:))))
        view.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(click(_:))))
    }

    public func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock()
        let callback = ready
        ready = nil
        lock.unlock()
        if let callback { DispatchQueue.main.async { callback() } }
    }

    @objc private func click(_ gesture: NSGestureRecognizer) {
        guard let view = gesture.view else { return }
        tap(gesture.location(in: view).x - view.bounds.midX, view.bounds.width, view.frame.width)
    }

    @objc private func pan(_ gesture: NSPanGestureRecognizer) {
        let event: Drag
        switch gesture.state {
        case .began: event = .began
        case .changed: event = .moved(gesture.translation(in: gesture.view?.superview))
        case .ended: event = .ended(gesture.velocity(in: gesture.view?.superview).x)
        case .cancelled, .failed: event = .cancelled
        default: return
        }
        drag(event) { self.click(gesture) }
    }

    public static func rotate(_ node: SCNNode, key: String, from: SCNVector4, to: SCNVector4,
                              duration: Double? = nil, spring: (stiffness: CGFloat, damping: CGFloat, scale: Double, speed: CGFloat)? = nil) {
        let animation = CASpringAnimation(keyPath: "rotation")
        animation.fromValue = NSValue(scnVector4: from)
        animation.toValue = NSValue(scnVector4: to)
        if let spring {
            animation.mass = 1
            animation.stiffness = spring.stiffness
            animation.damping = spring.damping
            animation.duration = animation.settlingDuration * spring.scale
            animation.initialVelocity = spring.speed
        } else if let duration {
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.fillMode = .forwards
        } else { return }
        node.addAnimation(animation, forKey: key)
    }

    public static func scroll(_ material: SCNMaterialProperty, key: String, offset: CGPoint, duration: Double,
                              cycle: (start: Double, delay: Double, period: Double)? = nil) {
        let initial = material.contentsTransform
        let animation = CABasicAnimation(keyPath: "contentsTransform")
        animation.fromValue = NSValue(scnMatrix4: initial)
        animation.toValue = NSValue(scnMatrix4: SCNMatrix4Translate(initial, offset.x, offset.y, 0))
        animation.duration = duration
        if let cycle {
            animation.fillMode = .forwards
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.beginTime = cycle.delay
            let group = CAAnimationGroup()
            group.animations = [animation]
            group.beginTime = cycle.start
            group.duration = cycle.period
            group.repeatCount = .infinity
            material.addAnimation(group, forKey: key)
        } else {
            animation.timingFunction = CAMediaTimingFunction(name: .linear)
            animation.autoreverses = true
            animation.repeatCount = .infinity
            material.addAnimation(animation, forKey: key)
        }
    }

    public static func gradient(size: CGSize, colors: [CGColor], locations: [NSNumber], scale: CGFloat, space: CGColorSpace) -> CGImage? {
        let gradient = CAGradientLayer()
        gradient.bounds = CGRect(origin: .zero, size: size)
        gradient.startPoint = .zero
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.colors = colors
        gradient.locations = locations
        return LoomLayerSnapshot.image(of: gradient, native: (scale, space))
    }

    public static func preserveOpacity(_ particles: SCNParticleSystem, fallback: [CGFloat]) {
        guard let size = particles.propertyControllers?[.size], let color = particles.propertyControllers?[.color] else { return }
        let animation = CAKeyframeAnimation()
        if let existing = color.animation as? CAKeyframeAnimation,
           let values = existing.values as? [NSColor], !values.isEmpty {
            animation.keyTimes = existing.keyTimes
            animation.values = values.map { $0.alphaComponent }
        } else {
            animation.values = fallback
        }
        particles.propertyControllers = [.size: size, .opacity: SCNParticlePropertyController(animation: animation)]
    }
}

public final class LoomSceneParticles {
    private let view: SCNView
    private var nodes: [SCNNode] = []
    private var system: SCNParticleSystem? { nodes.first?.particleSystems?.first }
    public var ready: Bool { system != nil }
    private var visible = false

    public init(view: SCNView) {
        self.view = view
    }

    public func install(_ scene: SCNScene, names: [String]) {
        let found = names.compactMap { scene.rootNode.childNode(withName: $0, recursively: false) }
        nodes = found.count == names.count ? found : []
        if !visible { nodes.forEach { $0.removeFromParentNode() } }
        view.scene = scene
    }

    public func setOpacity(_ opacity: CGFloat, reduced: Bool) {
        visible = opacity > 0
        view.scene?.isPaused = reduced
        if visible {
            for node in nodes where node.parent == nil { view.scene?.rootNode.addChildNode(node) }
        }
        view._change(opacity: opacity, animated: !reduced) { [weak self] finished in
            guard let self, finished, !self.visible else { return }
            self.nodes.forEach { $0.removeFromParentNode() }
        }
    }

    public func setPaused(_ paused: Bool) { view.scene?.isPaused = paused }

    public func ramp(speed: (from: Double, to: Double, final: Double),
                     stretch: (from: Double, to: Double), duration: Double) {
        guard let particles = system else { return }
        for (key, from, to) in [("speedFactor", speed.from, speed.to), ("stretchFactor", stretch.from, stretch.to)] {
            if duration == 0 {
                particles.removeAnimation(forKey: key)
                continue
            }
            let animation = CABasicAnimation(keyPath: key)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.fillMode = .forwards
            particles.addAnimation(animation, forKey: key)
        }
        particles.speedFactor = .init(speed.final)
        particles.stretchFactor = .init(stretch.to)
    }
}
