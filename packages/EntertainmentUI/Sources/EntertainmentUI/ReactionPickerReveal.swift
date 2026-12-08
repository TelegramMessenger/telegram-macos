import AppKit
import QuartzCore

struct ReactionPickerReveal {
    static let duration: CFTimeInterval = 0.3
    static let geometryAnimationKey = "reactionPickerReveal.geometry"

    private let frames: [CGRect]
    private let source: CGRect
    private let target: CGRect

    init(source: CGRect, target: CGRect) {
        self.source = source
        self.target = target
        let steps = 36
        self.frames = (0 ... steps).map { step in
            Self.frame(at: Double(step) / Double(steps) * Self.duration, from: source, to: target)
        }
    }

    func frame(at elapsed: CFTimeInterval) -> CGRect {
        Self.frame(at: elapsed, from: source, to: target)
    }

    private static func frame(at elapsed: CFTimeInterval, from source: CGRect, to target: CGRect) -> CGRect {
        let swell = source.insetBy(dx: -2, dy: -1.5)
        let anticipation = CGFloat(sin(min(1, elapsed / 0.05) * .pi / 2))
        let start = interpolate(source, swell, progress: anticipation)
        let progress = CGFloat(1 - pow(1 - min(1, max(0, (elapsed - 0.03) / 0.25)), 3))
        return interpolate(start, target, progress: progress)
    }

    func animateMask(on layer: CALayer) {
        let mask = CALayer()
        mask.frame = layer.bounds
        mask.backgroundColor = NSColor.black.cgColor
        mask.cornerRadius = layer.cornerRadius
        if #available(macOS 10.15, *) {
            mask.cornerCurve = layer.cornerCurve
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak layer, weak mask] in
            guard let layer, let mask, layer.mask === mask else { return }
            layer.mask = nil
        }
        layer.mask = mask
        animateGeometry(on: mask)
        CATransaction.commit()
    }

    func animateMaterial(on layer: CALayer) {
        animateGeometry(on: layer)
    }

    static func screenFrame(of sticker: CALayer, in view: NSView) -> CGRect? {
        guard let window = view.window, let root = view.layer else { return nil }
        let rect: CGRect
        if let sample = sticker.presentation(), let presentedRoot = root.presentation() {
            rect = sample.convert(sample.bounds, to: presentedRoot)
        } else {
            rect = sticker.convert(sticker.bounds, to: root)
        }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    static func moveSticker(_ sticker: CALayer, from source: CGRect, into slot: CALayer) -> CALayer {
        let container = CALayer()
        container.frame = slot.bounds
        slot.addSublayer(container)
        container.addSublayer(sticker)

        let start = slot.convert(source, to: container)
        let end = container.bounds
        let anchor = sticker.anchorPoint
        func anchorPosition(in rect: CGRect) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * anchor.x, y: rect.minY + rect.height * anchor.y)
        }
        func transform(to rect: CGRect) -> CATransform3D {
            CATransform3DMakeScale(rect.width / sticker.bounds.width, rect.height / sticker.bounds.height, 1)
        }
        sticker.position = anchorPosition(in: end)
        sticker.transform = transform(to: end)
        guard start != end else { return container }

        let position = CABasicAnimation(keyPath: "position")
        position.duration = duration
        position.fromValue = NSValue(point: anchorPosition(in: start))
        position.toValue = NSValue(point: sticker.position)
        let scale = CABasicAnimation(keyPath: "transform")
        scale.duration = duration
        scale.fromValue = NSValue(caTransform3D: transform(to: start))
        scale.toValue = NSValue(caTransform3D: sticker.transform)
        let motion = CAAnimationGroup()
        motion.animations = [position, scale]
        motion.duration = duration
        motion.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        motion.fillMode = .backwards
        sticker.add(motion, forKey: geometryAnimationKey)
        return container
    }

    private func animateGeometry(on layer: CALayer) {
        let bounds = frames.map { frame in
            NSValue(rect: CGRect(origin: layer.bounds.origin, size: frame.size))
        }
        let positions = frames.map { frame in
            let anchorY = layer.isGeometryFlipped ? layer.anchorPoint.y : (1 - layer.anchorPoint.y)
            return NSValue(point: CGPoint(
                x: layer.position.x + frame.minX - target.minX + (frame.width - target.width) * layer.anchorPoint.x,
                y: layer.position.y + frame.minY - target.minY + (frame.height - target.height) * anchorY
            ))
        }
        let group = CAAnimationGroup()
        group.duration = Self.duration
        group.animations = [
            Self.animation(keyPath: "bounds", values: bounds),
            Self.animation(keyPath: "position", values: positions),
        ]
        layer.add(group, forKey: Self.geometryAnimationKey)
    }

    private static func interpolate(_ start: CGRect, _ end: CGRect, progress: CGFloat) -> CGRect {
        CGRect(
            x: start.minX + (end.minX - start.minX) * progress,
            y: start.minY + (end.minY - start.minY) * progress,
            width: start.width + (end.width - start.width) * progress,
            height: start.height + (end.height - start.height) * progress
        )
    }

    private static func animation(keyPath: String, values: [Any]) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.duration = duration
        animation.calculationMode = .linear
        animation.values = values
        return animation
    }
}
