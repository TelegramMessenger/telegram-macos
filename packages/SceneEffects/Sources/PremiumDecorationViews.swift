import Foundation
import LoomAppKit
import SceneKit
import SwiftSignalKit

public protocol PremiumDecorationProtocol {
    func setVisible(_ visible: Bool)
    func resetAnimation()
    func startAnimation()
}

public extension PremiumDecorationProtocol {
    func resetAnimation() {
    }

    func startAnimation() {
    }
}

public class PremiumParticleSceneView: PremiumDecorationProtocol {
    class var sceneName: String { "swirl" }
    class var particleNames: [String] { ["particles"] }
    class var visibleOpacity: CGFloat { 0.6 }

    public let sceneView: SCNView
    private let sceneDisposable = MetaDisposable()
    private var particles: [SCNNode] = []

    public init(frame: CGRect) {
        self.sceneView = SCNView(frame: frame)
        self.sceneView.backgroundColor = .clear
        sceneView.wantsLayer = true
        sceneView.layer?.opacity = 0
        self.sceneDisposable.set(BundledScene.load(Self.sceneName, apply: { [weak self] scene in
            self?.apply(scene)
        }))
    }

    deinit {
        self.sceneDisposable.dispose()
    }

    private func apply(_ scene: SCNScene) {
        self.sceneView.scene = scene
        let nodes = Self.particleNames.compactMap { scene.rootNode.childNode(withName: $0, recursively: false) }
        self.particles = nodes.count == Self.particleNames.count ? nodes : []
    }

    public func setVisible(_ visible: Bool) {
        if visible, let first = self.particles.first, first.parent == nil {
            for node in self.particles {
                self.sceneView.scene?.rootNode.addChildNode(node)
            }
        }
        sceneView._change(opacity: visible ? Self.visibleOpacity : 0.0, animated: true, completion: { [weak self] finished in
            if let self, finished && !visible && self.particles.first?.parent != nil {
                for node in self.particles {
                    node.removeFromParentNode()
                }
            }
        })
    }

    public func resetAnimation() {
    }

    public func startAnimation() {
    }
}

public final class BadgeStarsView: PremiumParticleSceneView {
    override class var sceneName: String { "badge" }
    override class var particleNames: [String] { ["leftParticles", "rightParticles"] }
}

public final class FasterStarsView: PremiumParticleSceneView {
    override class var sceneName: String { "lightspeed" }
    override class var visibleOpacity: CGFloat { 0.4 }

    private var playing = false

    private var particleSystem: SCNParticleSystem? {
        return self.sceneView.scene?.rootNode.childNode(withName: "particles", recursively: false)?.particleSystems?.first
    }

    private func animate(_ particles: SCNParticleSystem, _ keyPath: String, from: Double, to: Double, duration: Double) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.fillMode = .forwards
        particles.addAnimation(animation, forKey: keyPath)
    }

    public override func startAnimation() {
        guard !self.playing, let particles = self.particleSystem else {
            return
        }
        self.playing = true
        animate(particles, "speedFactor", from: 1.0, to: 1.8, duration: 0.8)
        particles.speedFactor = 3.0
        animate(particles, "stretchFactor", from: 0.05, to: 0.3, duration: 0.8)
        particles.stretchFactor = 0.3
    }

    public override func resetAnimation() {
        guard self.playing, let particles = self.particleSystem else {
            return
        }
        self.playing = false
        animate(particles, "speedFactor", from: 3.0, to: 1.0, duration: 0.35)
        particles.speedFactor = 1.0
        animate(particles, "stretchFactor", from: 0.3, to: 0.05, duration: 0.35)
        particles.stretchFactor = 0.05
    }
}

public final class SwirlStarsView: PremiumParticleSceneView {}
