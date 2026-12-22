import Foundation
import Colors; import FoundationUtils
import LoomUI
import SceneKit
import SwiftSignalKit

func rad2deg(_ number: Float) -> Float {
    return number * 180.0 / .pi
}

public class PremiumRotatingSceneView: NSObject, SCNSceneRendererDelegate {
    class var sceneName: String { "star2" }

    public let sceneView: SCNView
    private let tapDelay = MetaDisposable()
    private let sceneDisposable = MetaDisposable()
    private let appearanceDelay = MetaDisposable()
    private var previousAngle: Float = 0.0
    private var didSetReady = false
    private var starHidden: Bool?

    public var sceneBackground: PlatformColor = .clear {
        didSet {
            sceneView.backgroundColor = sceneBackground.nsColor
        }
    }

    deinit {
        appearanceDelay.dispose()
        tapDelay.dispose()
        sceneDisposable.dispose()
    }

    public required init(frame: CGRect) {
        self.sceneView = SCNView(frame: frame)
        self.sceneView.backgroundColor = .clear
        super.init()
        sceneView.wantsLayer = true
        sceneView.autoresizingMask = [.width, .height]
        sceneView.layer?.masksToBounds = false
        self.sceneDisposable.set(BundledScene.load(Self.sceneName, apply: { [weak self] scene in
            self?.apply(scene)
        }))
        sceneView.addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:))))
        sceneView.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(self.handleTap(_:))))
    }

    private var star: SCNNode? {
        return self.sceneView.scene?.rootNode.childNode(withName: "star", recursively: false)
    }

    @objc private func handleTap(_ gesture: NSGestureRecognizer) {
        guard let node = self.star else {
            return
        }
        var left = true
        if let view = gesture.view {
            let point = gesture.location(in: view)
            let distanceFromCenter = abs(point.x - view.bounds.midX) * view.frame.width / max(1, view.bounds.width)
            if distanceFromCenter > 60.0 {
                return
            }
            if point.x > view.bounds.midX {
                left = false
            }
        }
        if node.animationKeys.contains("tapRotate") {
            self.playAppearanceAnimation(velocity: nil, mirror: left, explode: true)
            return
        }
        let initial = node.rotation
        let target = SCNVector4(x: 0.0, y: 1.0, z: 0.0, w: left ? -0.6 : 0.6)
        let animation = CASpringAnimation(keyPath: "rotation")
        animation.fromValue = NSValue(scnVector4: initial)
        animation.toValue = NSValue(scnVector4: target)
        animation.duration = 0.25
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.fillMode = .forwards
        node.addAnimation(animation, forKey: "tapRotate")
        node.rotation = target
        tapDelay.set((Signal<NoValue, NoError>.complete() |> delay(0.25, queue: .mainQueue())).start(completed: {
            node.rotation = initial
            let springAnimation = CASpringAnimation(keyPath: "rotation")
            springAnimation.fromValue = NSValue(scnVector4: target)
            springAnimation.toValue = NSValue(scnVector4: SCNVector4(x: 0.0, y: 1.0, z: 0.0, w: 0.0))
            springAnimation.mass = 1.0
            springAnimation.stiffness = 21.0
            springAnimation.damping = 5.8
            springAnimation.duration = springAnimation.settlingDuration * 0.8
            node.addAnimation(springAnimation, forKey: "tapRotate")
        }))
    }

    @objc private func handlePan(_ gesture: NSPanGestureRecognizer) {
        guard let node = self.star else {
            return
        }
        node.removeAnimation(forKey: "rotate", blendOutDuration: 0.1)
        node.removeAnimation(forKey: "tapRotate", blendOutDuration: 0.1)
        switch gesture.state {
        case .began:
            self.previousAngle = 0.0
        case .changed:
            let translation = gesture.translation(in: gesture.view?.superview)
            let x = Float(translation.x)
            let y = Float(-translation.y)
            let anglePan = sqrt(pow(x, 2) + pow(y, 2)) * Float.pi / 180.0
            self.previousAngle = anglePan
            node.rotation = SCNVector4(x: CGFloat(-y), y: CGFloat(x), z: 0, w: CGFloat(anglePan))
        case .ended:
            if self.previousAngle == 0 {
                handleTap(gesture)
                return
            }
            let velocity = gesture.velocity(in: gesture.view?.superview)
            let smallAngle = self.previousAngle < .pi / 2 && self.previousAngle > -.pi / 2 && abs(velocity.x) < 200
            self.playAppearanceAnimation(velocity: velocity.x, smallAngle: smallAngle, explode: !smallAngle && abs(velocity.x) > 600)
            node.rotation = SCNVector4(x: 0.0, y: 1.0, z: 0.0, w: 0.0)
        default:
            break
        }
    }

    func prepare(_ scene: SCNScene) {
        self.sceneView.backgroundColor = .clear
    }

    private func apply(_ scene: SCNScene) {
        self.prepare(scene)
        if let starHidden {
            scene.rootNode.childNode(withName: "star", recursively: false)?.isHidden = starHidden
        }
        self.sceneView.preferredFramesPerSecond = 120
        self.sceneView.isJitteringEnabled = true
        self.sceneView.scene = scene
        self.sceneView.delegate = self
    }

    public func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        if !self.didSetReady {
            self.didSetReady = true
            self.setupGradientAnimation()
            self.setupShineAnimation()
            self.playAppearanceAnimation(explode: true)
        }
    }

    private func setupGradientAnimation() {
        guard let node = self.star, let diffuse = node.geometry?.materials.first?.diffuse else {
            return
        }
        let initial = diffuse.contentsTransform
        let animation = CABasicAnimation(keyPath: "contentsTransform")
        animation.duration = 4.5
        animation.fromValue = NSValue(scnMatrix4: initial)
        animation.toValue = NSValue(scnMatrix4: SCNMatrix4Translate(initial, -0.35, 0.35, 0))
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        animation.autoreverses = true
        animation.repeatCount = .infinity
        diffuse.addAnimation(animation, forKey: "gradient")
    }

    func setupShineAnimation() {
        guard let node = self.star, let material = node.geometry?.materials.first else {
            return
        }
        Self.addShimmer(to: material.emission, delay: 0.6, period: 3.0)
        if #available(macOS 14.0, *) {
            material.metalness.intensity = 0.2
        }
    }

    static func addShimmer(to emission: SCNMaterialProperty, delay: CFTimeInterval, period: CFTimeInterval) {
        let initial = emission.contentsTransform
        let animation = CABasicAnimation(keyPath: "contentsTransform")
        animation.fillMode = .forwards
        animation.fromValue = NSValue(scnMatrix4: initial)
        animation.toValue = NSValue(scnMatrix4: SCNMatrix4Translate(initial, -1.6, 0.0, 0.0))
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.beginTime = delay
        animation.duration = 0.9
        let group = CAAnimationGroup()
        group.animations = [animation]
        group.beginTime = 1.0
        group.duration = period
        group.repeatCount = .infinity
        emission.addAnimation(group, forKey: "shimmer")
    }

    public func showStar() {
        starHidden = false
        self.star?.isHidden = false
    }

    public func hideStar() {
        starHidden = true
        self.star?.isHidden = true
    }

    private func playAppearanceAnimation(velocity: CGFloat? = nil, smallAngle: Bool = false, mirror: Bool = false, explode: Bool = false) {
        guard let scene = self.sceneView.scene, let node = self.star else {
            return
        }
        if explode, let node = scene.rootNode.childNode(withName: "swirl", recursively: false), let particles = scene.rootNode.childNode(withName: "particles", recursively: false) {
            let particleSystem = particles.particleSystems?.first
            particleSystem?.particleColorVariation = SCNVector4(0.15, 0.2, 0.35, 0.3)
            particleSystem?.particleVelocity = 2.2
            particleSystem?.birthRate = 4.5
            particleSystem?.particleLifeSpan = 2.0
            node.physicsField?.isActive = true
            appearanceDelay.set((Signal<NoValue, NoError>.complete() |> delay(1.0, queue: .mainQueue())).start(completed: {
                node.physicsField?.isActive = false
                particles.particleSystems?.first?.birthRate = 1.2
                particleSystem?.particleVelocity = 1.65
                particleSystem?.particleLifeSpan = 4.0
            }))
        }
        let from = node.presentation.rotation
        node.removeAnimation(forKey: "tapRotate")
        var toValue: Float = smallAngle ? 0.0 : .pi * 2.0
        if let velocity = velocity, !smallAngle && abs(velocity) > 200 && velocity < 0.0 {
            toValue *= -1
        }
        if mirror {
            toValue *= -1
        }
        let to = SCNVector4(x: 0.0, y: 1.0, z: 0.0, w: CGFloat(toValue))
        let distance = rad2deg(Float(to.w - from.w))
        let springAnimation = CASpringAnimation(keyPath: "rotation")
        springAnimation.fromValue = NSValue(scnVector4: from)
        springAnimation.toValue = NSValue(scnVector4: to)
        springAnimation.mass = 1.0
        springAnimation.stiffness = 21.0
        springAnimation.damping = 5.8
        springAnimation.duration = springAnimation.settlingDuration * 0.75
        springAnimation.initialVelocity = velocity.flatMap { abs($0 / CGFloat(distance)) } ?? 1.7
        node.addAnimation(springAnimation, forKey: "rotate")
    }

    public func playAgain() {
        self.playAppearanceAnimation(explode: true)
    }

    public func updateLayout(size: CGSize, transition _: ContainedViewLayoutTransition) {
        setCanvasSize(CGSize(width: size.width * 2, height: size.height * 2))
    }

    public func setCanvasSize(_ size: CGSize) {
        sceneView.bounds = CGRect(origin: .zero, size: size)
    }
}

public final class PremiumStarSceneView: PremiumRotatingSceneView {
}

public final class GoldenStarSceneView: PremiumRotatingSceneView {
    static func goldTexture() -> CGImage? {
        let gradient = CAGradientLayer()
        gradient.bounds = CGRect(x: 0, y: 0, width: 256, height: 256)
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.colors = [PlatformColor(rgb: 0xe57d02), PlatformColor(rgb: 0xf09903), PlatformColor(rgb: 0xf9b004), PlatformColor(rgb: 0xfdd219)].map { $0.cgColor }
        gradient.locations = [0, 0.25, 0.5, 0.75]
        return LoomLayerSnapshot.image(of: gradient, native: (System.backingScale, deviceColorSpace))
    }

    override func prepare(_ scene: SCNScene) {
        let particleColor = PlatformColor(rgb: 0xf9b004)
        if let node = scene.rootNode.childNode(withName: "star", recursively: false) {
            node.geometry?.materials.first?.diffuse.contents = Self.goldTexture()
            for name in ["coins_left", "coins_right"] {
                if let node = scene.rootNode.childNode(withName: name, recursively: false), let particleSystem = node.particleSystems?.first {
                    Self.tint(particleSystem, intensity: 1.0, color: particleColor, variation: SCNVector4Make(0.07, 0.0, 0.1, 0.0))
                    node.isHidden = false
                }
            }
            for name in ["particles_left", "particles_right", "particles_left_bottom", "particles_right_bottom", "particles_center"] {
                if let node = scene.rootNode.childNode(withName: name, recursively: false), let particleSystem = node.particleSystems?.first {
                    Self.tint(particleSystem, intensity: min(1.0, 2.0 * particleSystem.particleIntensity), color: particleColor, variation: SCNVector4Make(0.1, 0.0, 0.12, 0.0))
                }
            }
        }
    }

    private static func tint(_ particleSystem: SCNParticleSystem, intensity: CGFloat, color: PlatformColor, variation: SCNVector4) {
        particleSystem.particleIntensity = intensity
        particleSystem.particleIntensityVariation = 0.05
        particleSystem.particleColor = color.nsColor
        particleSystem.particleColorVariation = variation
        if let propertyControllers = particleSystem.propertyControllers, let sizeController = propertyControllers[.size], let colorController = propertyControllers[.color] {
            let animation = CAKeyframeAnimation()
            if let existing = colorController.animation as? CAKeyframeAnimation {
                animation.keyTimes = existing.keyTimes
                animation.values = existing.values?.compactMap { ($0 as? NSColor)?.alphaComponent } ?? []
            } else {
                animation.values = [0.0, 1.0, 1.0, 0.0]
            }
            particleSystem.propertyControllers = [
                .size: sizeController,
                .opacity: SCNParticlePropertyController(animation: animation)
            ]
        }
    }
}

public final class PremiumCoinSceneView: PremiumRotatingSceneView {
    public enum Mode {
        case business
        case affiliate
    }

    public var mode: Mode = .business

    override class var sceneName: String { "coin" }

    override func setupShineAnimation() {
        guard let star = self.sceneView.scene?.rootNode.childNode(withName: "star", recursively: false) else {
            return
        }
        for node in star.childNodes {
            guard let material = node.geometry?.materials.first else {
                return
            }
            material.metalness.intensity = ["Business", "Affiliate", "Plane"].contains(node.name) ? 0.1 : 0.3
            Self.addShimmer(to: material.emission, delay: 1.1, period: 4.0)
        }
        let visibleLogo = mode == .business ? "Business" : "Affiliate"
        for node in star.childNodes where ["Business", "Affiliate"].contains(node.name) {
            node.isHidden = node.name != visibleLogo
        }
    }
}
