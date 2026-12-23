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
    fileprivate lazy var particles = LoomSceneParticles(view: sceneView)
    private var displayOptions: PlatformObservation?

    public init(frame: CGRect) {
        self.sceneView = SCNView(frame: frame)
        self.sceneView.backgroundColor = .clear
        sceneView.wantsLayer = true
        sceneView.layer?.opacity = 0
        displayOptions = Platform.current.accessibility.observeDisplayOptions { [weak self] in
            DispatchQueue.main.async { self?.refreshMotion() }
        }
        sceneDisposable.set(BundledScene.load(Self.sceneName, apply: { [weak self] scene in
            guard let self else { return }
            self.particles.install(scene, names: Self.particleNames)
            self.refreshMotion()
        }))
    }

    deinit {
        displayOptions?.cancel()
        sceneDisposable.dispose()
    }

    private func refreshMotion() {
        let reduced = Platform.current.accessibility.reduceMotion
        particles.setPaused(reduced)
        updateSpeed(active: nil, reduced: reduced)
    }

    fileprivate func updateSpeed(active: Bool?, reduced: Bool) {}

    public func setVisible(_ visible: Bool) {
        particles.setOpacity(visible ? Self.visibleOpacity : 0, reduced: Platform.current.accessibility.reduceMotion)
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

    public override func startAnimation() { updateSpeed(active: true, reduced: Platform.current.accessibility.reduceMotion) }
    public override func resetAnimation() { updateSpeed(active: false, reduced: Platform.current.accessibility.reduceMotion) }

    fileprivate override func updateSpeed(active: Bool?, reduced: Bool) {
        guard let transition = speed.update(active: active, reduced: reduced, ready: particles.ready) else { return }
        particles.ramp(speed: transition.speed, stretch: transition.stretch, duration: transition.duration)
    }
}

public final class SwirlStarsView: PremiumParticleSceneView {}
