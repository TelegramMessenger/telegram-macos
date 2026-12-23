import Foundation
import Colors; import FoundationUtils
import LoomUI
import LoomAppKit
import SceneKit
import SwiftSignalKit
import SceneSimulation
import PlatformServices
import TelegramMediaResources

extension BundledScene {
    static func scene(at url: URL, assets: URL? = Bundle.main.resourceURL) -> SCNScene? {
        guard let scene = try? SCNScene(url: url, options: nil) else { return nil }
        guard var textures = BundledScene(at: url, assets: assets) else { return scene }

        func resolve(_ systems: [SCNParticleSystem]?) {
            for system in systems ?? [] {
                if let url = textures.resolve(system.particleImage) { system.particleImage = url }
            }
        }

        scene.rootNode.enumerateHierarchy { node, _ in
            for material in node.geometry?.materials ?? [] {
                let properties = [material.diffuse, material.ambient, material.specular, material.emission, material.transparent,
                                  material.reflective, material.multiply, material.normal, material.displacement,
                                  material.ambientOcclusion, material.selfIllumination, material.metalness, material.roughness]
                for property in properties {
                    if let url = textures.resolve(property.contents) { property.contents = url }
                }
            }
            resolve(node.particleSystems)
        }
        resolve(scene.particleSystems)
        return scene
    }

    static func load(_ name: String, apply: @escaping (SCNScene) -> Void) -> Disposable {
        if let path = LocalBundleResources.path(name: name, ext: "scn") {
            if let scene = scene(at: URL(fileURLWithPath: path)) { apply(scene) }
            return EmptyDisposable
        }
        return (LocalBundleResources.url(name: name, ext: "scn")
        |> map { scene(at: $0) }
        |> deliverOnMainQueue).start(next: { scene in
            if let scene { apply(scene) }
        })
    }
}

extension PremiumParticleSceneView {
    public convenience init?(_ name: String, frame: CGRect) {
        guard let scene = PremiumParticleScene(name) else { return nil }
        let sceneView = SCNView(frame: frame)
        sceneView.backgroundColor = .clear
        sceneView.wantsLayer = true
        sceneView.layer?.opacity = 0
        self.init(scene, host: sceneView, particles: LoomSceneParticles(view: sceneView))
    }
}

public class PremiumRotatingSceneView {
    class var sceneName: String { "star2" }

    public let sceneView: SCNView
    private let tapDelay = MetaDisposable()
    private let sceneDisposable = MetaDisposable()
    private let appearanceDelay = MetaDisposable()
    private var previousAngle: CGFloat = 0.0
    private var driver: LoomSceneDriver?
    private var starHidden: Bool?
    private var displayOptions: PlatformObservation?
    private var playback = PremiumScenePlayback()

    public var sceneBackground: PlatformColor = .clear {
        didSet {
            sceneView.backgroundColor = sceneBackground.nsColor
        }
    }

    deinit {
        displayOptions?.cancel()
        appearanceDelay.dispose()
        tapDelay.dispose()
        sceneDisposable.dispose()
    }

    public required init(frame: CGRect) {
        self.sceneView = SCNView(frame: frame)
        self.sceneView.backgroundColor = .clear
        sceneView.wantsLayer = true
        sceneView.autoresizingMask = [.width, .height]
        sceneView.layer?.masksToBounds = false
        driver = LoomSceneDriver(view: sceneView, ready: { [weak self] in self?.refreshMotion(rendered: true) }, tap: { [weak self] offset, width, frame in
            self?.handleTap(offset: offset, width: width, frame: frame)
        }, drag: { [weak self] event, tap in self?.handlePan(event, tap: tap) })
        displayOptions = Platform.current.accessibility.observeDisplayOptions { [weak self] in
            DispatchQueue.main.async { self?.refreshMotion(rendered: false) }
        }
        sceneDisposable.set(BundledScene.load(Self.sceneName, apply: { [weak self] scene in self?.apply(scene) }))
    }

    private var star: SCNNode? {
        return self.sceneView.scene?.rootNode.childNode(withName: "star", recursively: false)
    }

    private func handleTap(offset: CGFloat, width: CGFloat, frame: CGFloat) {
        guard !Platform.current.accessibility.reduceMotion, let node = star,
              let angle = PremiumMotion.tap(offset: offset, width: width, frameWidth: frame) else { return }
        if node.animationKeys.contains("tapRotate") {
            self.playAppearanceAnimation(velocity: nil, mirror: angle < 0, explode: true)
            return
        }
        let initial = node.rotation
        let target = SCNVector4(x: 0.0, y: 1.0, z: 0.0, w: angle)
        LoomSceneDriver.rotate(node, key: "tapRotate", from: initial, to: target, duration: PremiumMotion.tapDuration)
        node.rotation = target
        tapDelay.set((Signal<NoValue, NoError>.complete() |> delay(PremiumMotion.tapDuration, queue: .mainQueue())).start(completed: {
            node.rotation = initial
            guard !Platform.current.accessibility.reduceMotion else { return }
            LoomSceneDriver.rotate(node, key: "tapRotate", from: target, to: SCNVector4(x: 0, y: 1, z: 0, w: 0),
                                   spring: PremiumMotion.spring(speed: nil))
        }))
    }

    private func handlePan(_ event: LoomSceneDriver.Drag, tap: () -> Void) {
        guard !Platform.current.accessibility.reduceMotion, let node = self.star else {
            return
        }
        node.removeAnimation(forKey: "rotate", blendOutDuration: 0.1)
        node.removeAnimation(forKey: "tapRotate", blendOutDuration: 0.1)
        switch event {
        case .began:
            tapDelay.set(nil)
            self.previousAngle = 0.0
        case let .moved(translation):
            previousAngle = PremiumMotion.drag(translation)
            node.rotation = SCNVector4(x: translation.y, y: translation.x, z: 0, w: previousAngle)
        case let .ended(velocity):
            if previousAngle == 0 { tap(); return }
            let release = PremiumMotion.release(angle: previousAngle, velocity: velocity)
            playAppearanceAnimation(velocity: velocity, smallAngle: release.reset, explode: release.burst)
        case .cancelled:
            node.rotation = SCNVector4(x: 0, y: 1, z: 0, w: 0)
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
        scene.isPaused = Platform.current.accessibility.reduceMotion
        sceneView.delegate = driver
        sceneView.scene = scene
    }

    private func refreshMotion(rendered: Bool) {
        guard let scene = sceneView.scene else { return }
        let reduced = Platform.current.accessibility.reduceMotion
        scene.isPaused = reduced
        if rendered && reduced { setupShine(reduced: true) }
        guard playback.shouldStart(rendered: rendered, reduced: reduced) else { return }
        setupShine(reduced: false)
        if let diffuse = star?.geometry?.materials.first?.diffuse {
            let gradient = PremiumMotion.gradient
            LoomSceneDriver.scroll(diffuse, key: "gradient", offset: gradient.offset, duration: gradient.duration)
        }
        playAppearanceAnimation(explode: true)
    }

    func setupShine(reduced: Bool) {
        guard let material = star?.geometry?.materials.first else { return }
        addShimmer(material.emission, coin: false, reduced: reduced)
        if #available(macOS 14.0, *) { material.metalness.intensity = 0.2 }
    }

    func addShimmer(_ emission: SCNMaterialProperty, coin: Bool, reduced: Bool) {
        guard let shine = PremiumMotion.shimmer(coin: coin, reduced: reduced) else { return }
        LoomSceneDriver.scroll(emission, key: "shimmer", offset: shine.offset, duration: shine.duration, cycle: shine.cycle)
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
        guard !Platform.current.accessibility.reduceMotion, let scene = sceneView.scene, let node = star else {
            return
        }
        if explode, let node = scene.rootNode.childNode(withName: "swirl", recursively: false), let particles = scene.rootNode.childNode(withName: "particles", recursively: false) {
            let particleSystem = particles.particleSystems?.first
            particleSystem?.particleColorVariation = SCNVector4(0.15, 0.2, 0.35, 0.3)
            func setBurst(_ active: Bool) {
                let values = PremiumMotion.particles(burst: active)
                particleSystem?.particleVelocity = values.speed
                particleSystem?.birthRate = values.rate
                particleSystem?.particleLifeSpan = values.lifetime
                node.physicsField?.isActive = active
            }
            setBurst(true)
            appearanceDelay.set((Signal<NoValue, NoError>.complete() |> delay(1.0, queue: .mainQueue())).start(completed: {
                setBurst(false)
            }))
        }
        let from = node.presentation.rotation
        node.removeAnimation(forKey: "tapRotate")
        tapDelay.set(nil)
        node.rotation = SCNVector4(x: 0, y: 1, z: 0, w: 0)
        let spin = PremiumMotion.spin(from: from.w, velocity: velocity, reset: smallAngle, mirror: mirror)
        let to = SCNVector4(x: 0, y: 1, z: 0, w: spin.angle)
        LoomSceneDriver.rotate(node, key: "rotate", from: from, to: to, spring: PremiumMotion.spring(speed: spin.speed))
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
        LoomSceneDriver.gradient(size: CGSize(width: 256, height: 256),
            colors: PremiumMotion.gold.map { PlatformColor(rgb: $0).cgColor }, locations: [0, 0.25, 0.5, 0.75],
            scale: System.backingScale, space: deviceColorSpace)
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
        LoomSceneDriver.preserveOpacity(particleSystem, fallback: [0, 1, 1, 0])
    }
}

public final class PremiumCoinSceneView: PremiumRotatingSceneView {
    public enum Mode {
        case business
        case affiliate
    }

    public var mode: Mode = .business {
        didSet { if let scene = sceneView.scene { configureCoin(scene) } }
    }

    override class var sceneName: String { "coin" }

    override func prepare(_ scene: SCNScene) {
        super.prepare(scene)
        configureCoin(scene)
    }

    private func configureCoin(_ scene: SCNScene) {
        guard let star = scene.rootNode.childNode(withName: "star", recursively: false) else { return }
        for node in star.childNodes {
            let style = PremiumMotion.coinMaterial(name: node.name, business: mode == .business)
            if let hidden = style.hidden { node.isHidden = hidden }
            node.geometry?.materials.first?.metalness.intensity = style.metalness
        }
    }

    override func setupShine(reduced: Bool) {
        guard let star = sceneView.scene?.rootNode.childNode(withName: "star", recursively: false) else { return }
        for node in star.childNodes {
            guard let material = node.geometry?.materials.first else { continue }
            addShimmer(material.emission, coin: true, reduced: reduced)
        }
    }
}
