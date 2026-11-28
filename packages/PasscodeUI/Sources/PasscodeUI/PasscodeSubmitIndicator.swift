import Cocoa
import QuartzCore

final class PasscodeSubmitIndicator: NSView {
    static let ringWidth: CGFloat = 2
    static let ringInset: CGFloat = 4.5
    static let arcLength: CGFloat = 0.28
    static let revolution: CFTimeInterval = 0.85
    static let arrowAway = CATransform3DConcat(CATransform3DMakeScale(0.4, 0.4, 1), CATransform3DMakeTranslation(5, 0, 0))
    static let arrowReturn = CATransform3DConcat(CATransform3DMakeScale(0.4, 0.4, 1), CATransform3DMakeTranslation(-5, 0, 0))

    private struct Snapshot {
        let path: CGPath?
        let lineWidth: CGFloat
        let strokeEnd: CGFloat
        let arrowOpacity: Float
        let arrowTransform: CATransform3D
    }

    private let containerLayer = CALayer()
    private let spinLayer = CALayer()
    private let shapeLayer = CAShapeLayer()
    private let arrowLayer = CALayer()
    private var transition: UInt64 = 0
    private(set) var isVerifying = false
    private(set) var verifyingSince: CFTimeInterval = 0
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var clock: () -> CFTimeInterval = { CACurrentMediaTime() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        shapeLayer.fillColor = nil
        shapeLayer.lineCap = .round
        arrowLayer.contentsGravity = .resizeAspect
        spinLayer.addSublayer(shapeLayer)
        containerLayer.addSublayer(spinLayer)
        containerLayer.addSublayer(arrowLayer)
        layer?.addSublayer(containerLayer)
        setAccessibilityElement(false)
        applyGeometry()
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool {
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func layout() {
        super.layout()
        applyGeometry()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        withoutActions {
            for layer in [containerLayer, spinLayer, shapeLayer, arrowLayer] {
                layer.contentsScale = scale
            }
        }
    }

    func update(color: NSColor, arrow: CGImage?, arrowSize: NSSize) {
        withoutActions {
            shapeLayer.strokeColor = color.cgColor
            arrowLayer.contents = arrow
            arrowLayer.bounds = CGRect(origin: .zero, size: arrowSize)
        }
    }

    func remainingHold(_ hold: CFTimeInterval) -> CFTimeInterval {
        guard isVerifying else {
            return 0
        }
        return max(0, verifyingSince + hold - clock())
    }

    func reject(after hold: CFTimeInterval, _ completion: @escaping () -> Void) {
        guard isVerifying else {
            completion()
            return
        }
        let transition = self.transition
        let finish = { [weak self] in
            guard let self, self.transition == transition, self.isVerifying else {
                return
            }
            self.setVerifying(false, animated: true)
            completion()
        }
        let remaining = remainingHold(hold)
        if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: finish)
        } else {
            finish()
        }
    }

    var isSpinning: Bool {
        return spinLayer.animation(forKey: "spin") != nil
    }

    var modelState: (path: CGPath?, lineWidth: CGFloat, strokeEnd: CGFloat, arrowOpacity: Float) {
        return (shapeLayer.path, shapeLayer.lineWidth, shapeLayer.strokeEnd, arrowLayer.opacity)
    }

    var activeAnimationKeys: [String] {
        return (shapeLayer.animationKeys() ?? []) + (arrowLayer.animationKeys() ?? []).map { "arrow." + $0 }
    }

    var discPath: CGPath {
        return circle(radius: side / 4)
    }

    var ringPath: CGPath {
        return circle(radius: max(1, side / 2 - PasscodeSubmitIndicator.ringInset))
    }

    var discWidth: CGFloat {
        return side / 2
    }

    func setVerifying(_ verifying: Bool, animated: Bool) {
        guard verifying != isVerifying else {
            return
        }
        isVerifying = verifying
        if verifying {
            verifyingSince = clock()
        }
        transition &+= 1
        if !animated || reduceMotion() {
            shapeLayer.removeAllAnimations()
            arrowLayer.removeAllAnimations()
            if animated {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.2
                containerLayer.add(fade, forKey: "fade")
            }
            withoutActions {
                applyModel(verifying)
            }
            if verifying {
                startSpinning()
            } else {
                stopSpinning()
            }
            return
        }
        let from = snapshot()
        withoutActions {
            applyModel(verifying)
        }
        if verifying {
            animateIn(from: from)
        } else {
            animateOut(from: from)
        }
    }

    private var side: CGFloat {
        return min(bounds.width, bounds.height)
    }

    private func circle(radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
        return path
    }

    private func withoutActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func applyGeometry() {
        withoutActions {
            containerLayer.frame = bounds
            spinLayer.frame = bounds
            shapeLayer.frame = bounds
            arrowLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            applyModel(isVerifying)
        }
    }

    private func applyModel(_ verifying: Bool) {
        shapeLayer.path = verifying ? ringPath : discPath
        shapeLayer.lineWidth = verifying ? PasscodeSubmitIndicator.ringWidth : discWidth
        shapeLayer.strokeEnd = verifying ? PasscodeSubmitIndicator.arcLength : 1
        arrowLayer.opacity = verifying ? 0 : 1
        arrowLayer.transform = verifying ? PasscodeSubmitIndicator.arrowAway : CATransform3DIdentity
    }

    private func snapshot() -> Snapshot {
        let shape = shapeLayer.presentation() ?? shapeLayer
        let arrow = arrowLayer.presentation() ?? arrowLayer
        return Snapshot(path: shape.path, lineWidth: shape.lineWidth, strokeEnd: shape.strokeEnd, arrowOpacity: arrow.opacity, arrowTransform: arrow.transform)
    }

    private func animateIn(from: Snapshot) {
        let morph = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        animate(shapeLayer, "path", from: from.path, to: ringPath, duration: 0.34, timing: morph)
        animate(shapeLayer, "lineWidth", from: from.lineWidth, to: PasscodeSubmitIndicator.ringWidth, duration: 0.34, timing: morph)
        animate(shapeLayer, "strokeEnd", from: from.strokeEnd, to: PasscodeSubmitIndicator.arcLength, duration: 0.45, delay: 0.06, timing: CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1))
        animate(arrowLayer, "opacity", from: from.arrowOpacity, to: Float(0), duration: 0.1, timing: CAMediaTimingFunction(name: .linear))
        animate(arrowLayer, "transform", from: from.arrowTransform, to: PasscodeSubmitIndicator.arrowAway, duration: 0.16, timing: CAMediaTimingFunction(name: .easeIn))
        startSpinning()
    }

    private func animateOut(from: Snapshot) {
        let gap = max(0, 1 - from.strokeEnd)
        let close = 0.22 * Double(min(1, gap / (1 - PasscodeSubmitIndicator.arcLength)))
        animate(shapeLayer, "strokeEnd", from: from.strokeEnd, to: CGFloat(1), duration: max(close, 0.01), timing: CAMediaTimingFunction(name: .easeOut))
        let delay = close * 0.45
        spring(shapeLayer, "path", from: from.path, to: discPath, delay: delay)
        spring(shapeLayer, "lineWidth", from: from.lineWidth, to: discWidth, delay: delay)
        let arrowFrom = from.arrowOpacity < 0.05 ? PasscodeSubmitIndicator.arrowReturn : from.arrowTransform
        animate(arrowLayer, "opacity", from: from.arrowOpacity, to: Float(1), duration: 0.18, delay: delay + 0.04, timing: CAMediaTimingFunction(name: .easeOut))
        spring(arrowLayer, "transform", from: arrowFrom, to: CATransform3DIdentity, delay: delay + 0.04)
        let transition = self.transition
        DispatchQueue.main.asyncAfter(deadline: .now() + close + 0.05) { [weak self] in
            guard let self, self.transition == transition else {
                return
            }
            self.stopSpinning()
        }
    }

    private func animate(_ layer: CALayer, _ keyPath: String, from: Any?, to: Any?, duration: CFTimeInterval, delay: CFTimeInterval = 0, timing: CAMediaTimingFunction) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = timing
        schedule(animation, on: layer, keyPath: keyPath, delay: delay)
    }

    private func spring(_ layer: CALayer, _ keyPath: String, from: Any?, to: Any?, delay: CFTimeInterval) {
        let animation = CASpringAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.mass = 1
        animation.stiffness = 420
        animation.damping = 26
        animation.duration = animation.settlingDuration
        schedule(animation, on: layer, keyPath: keyPath, delay: delay)
    }

    private func schedule(_ animation: CAAnimation, on layer: CALayer, keyPath: String, delay: CFTimeInterval) {
        if delay > 0 {
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
            animation.fillMode = .backwards
        }
        layer.add(animation, forKey: keyPath)
    }

    private func startSpinning() {
        guard !isSpinning else {
            return
        }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = CGFloat.pi * 2
        spin.duration = PasscodeSubmitIndicator.revolution
        spin.repeatCount = .infinity
        spin.timingFunction = CAMediaTimingFunction(name: .linear)
        spin.isRemovedOnCompletion = false
        spinLayer.add(spin, forKey: "spin")
    }

    private func stopSpinning() {
        spinLayer.removeAnimation(forKey: "spin")
    }
}
