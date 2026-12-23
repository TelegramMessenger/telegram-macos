import Foundation
import LoomAppKit
import LoomCore
import PlatformServices
import SceneSimulation
import SwiftSignalKit

public final class PremiumParticleSceneView {
    private let scene: PremiumParticleScene
    private let particles: LoomSceneParticles
    private let sceneDisposable = MetaDisposable()
    private var displayOptions: PlatformObservation?
    private var speed = PremiumStarSpeed()

    public let nativeHost: LoomHost

    init(_ scene: PremiumParticleScene, host: LoomHost, particles: LoomSceneParticles) {
        self.scene = scene
        nativeHost = host
        self.particles = particles
        displayOptions = Platform.current.accessibility.observeDisplayOptions { [weak self] in
            DispatchQueue.main.async { self?.refreshMotion() }
        }
        sceneDisposable.set(BundledScene.load(scene.rawValue) { [weak self] resource in
            self?.particles.install(resource, names: scene.nodes)
            self?.refreshMotion()
        })
    }

    deinit {
        displayOptions?.cancel()
        sceneDisposable.dispose()
    }

    public func setVisible(_ visible: Bool) {
        particles.setOpacity(visible ? scene.opacity : 0, reduced: Platform.current.accessibility.reduceMotion)
    }

    public func refreshMotion(active: Bool? = nil) {
        let reduced = Platform.current.accessibility.reduceMotion
        if active == nil { particles.setPaused(reduced) }
        guard scene == .lightspeed, let transition = speed.update(active: active, reduced: reduced, ready: particles.ready) else { return }
        particles.ramp(speed: transition.speed, stretch: transition.stretch, duration: transition.duration)
    }
}
