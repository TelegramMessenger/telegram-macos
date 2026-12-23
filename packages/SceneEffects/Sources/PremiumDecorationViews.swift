import Foundation
import SceneKit
import SwiftSignalKit
import SceneSimulation
import PlatformServices
import LoomAppKit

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

    private var speed = PremiumStarSpeed()
    private var displayOptions: PlatformObservation?

    public override init(frame: CGRect) {
        super.init(frame: frame)
        displayOptions = Platform.current.accessibility.observeDisplayOptions { [weak self] in
            DispatchQueue.main.async {
                if Platform.current.accessibility.reduceMotion { self?.resetAnimation() }
            }
        }
    }

    deinit { displayOptions?.cancel() }

    public override func startAnimation() { update(active: true) }
    public override func resetAnimation() { update(active: false) }

    private func update(active: Bool) {
        guard let particles = sceneView.scene?.rootNode.childNode(withName: "particles", recursively: false)?.particleSystems?.first,
              let transition = speed.update(active: active, reduced: Platform.current.accessibility.reduceMotion) else { return }
        LoomSceneDriver.particleRamp(particles, speed: transition.speed, stretch: transition.stretch, duration: transition.duration)
    }
}

public final class SwirlStarsView: PremiumParticleSceneView {}
