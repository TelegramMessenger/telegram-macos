import Foundation
import PlatformServices
import InputDataUI
import LoomCore
import LoomUI
import Colors
import TelegramCore
import TelegramContext
import TelegramTheme

public func PlayConfetti(for window: PlatformWindow, playEffect _: Bool = false, stars: Bool = false) {
    guard !Platform.current.accessibility.reduceMotion else { return }
    let stage = ParticleStage()
    guard let size = stage.cover(window) else { return }
    let palette: [UInt32] = [0x56CE6B, 0xCD89D0, 0x1E9AFF, 0xFF8724]
    let colors = palette.map { presentation.contentFilter.apply(PlatformColor($0)).cgColor }
    let star = stars ? TelegramThemeHooks.shared.image(.iconPeerPremium).cgImage : nil
    let pictures = star.map { star in colors.map { LoomImageTransform.tinted(star, color: $0, space: deviceColorSpace) } }
    stage.burst(.confetti, size: size, stars: stars) { particle, sprite in
        let look = particle.sprite % colors.count
        if let pictures, particle.sprite < 4 {
            sprite.contents = pictures[look]
        } else {
            sprite.backgroundColor = colors[look]
            sprite.cornerRadius = particle.size.width / 2
        }
    }
}

final class ParticleStage: LoomLayerProvider {
    private let surface = SimpleLayer()
    private var sprites: [SimpleLayer] = []
    private var link: LoomFrameLink?
    private var started = false
    private var onLayout: ((CGSize) -> Void)?
    var onFinish: () -> Void = {}
    var nativeContent: LoomHostLayer { surface }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: LoomColorSpace, theme: LoomTheme) {
        guard !started, size.width > 0, size.height > 0, let onLayout else { return }
        started = true
        self.onLayout = nil
        onLayout(size)
    }

    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        onLayout = { [weak self] size in
            let sticker = SceneEffectsHooks.shared.inlineStickerContent(context, fileId, file)
            self?.burst(.strike, size: size) { particle, sprite in Self.fill(sprite, with: sticker, size: particle.size) }
        }
    }

    static func fill(_ sprite: SimpleLayer, with content: LayerContent, size: CGSize) {
        if let layer = content.make?(size) as? SimpleLayer { sprite.addSublayer(layer) }
    }

    fileprivate func cover(_ window: PlatformWindow) -> CGSize? {
        guard let content = window.contentHost, content.bounds.width >= 1, content.bounds.height >= 1, Hosts.current.overlay(surface, on: content) else { return nil }
        surface.masksToBounds = true
        surface.didExitHierarchy = { [self] in
            surface.didExitHierarchy = nil
            stop()
        }
        onFinish = { [weak surface] in surface?.removeFromSuperlayer() }
        return content.bounds.size
    }

    fileprivate func burst(_ effect: BurstSimulation.Effect, size: CGSize, stars: Bool = false, look: (BurstSimulation.Particle, SimpleLayer) -> Void) {
        var simulation = BurstSimulation(effect, size: size, stars: stars, reduceMotion: Platform.current.accessibility.reduceMotion,
                                         seed: UInt64.random(in: .min ... .max))
        for particle in simulation.particles { look(particle, add(size: particle.size, position: particle.position)) }
        let tick: (Double) -> Void = { [weak self] duration in
            guard let self else { return }
            withoutLayerActions {
                let done = simulation.advance(duration, reduceMotion: Platform.current.accessibility.reduceMotion)
                if simulation.hidden { self.surface.isHidden = true }
                for (index, p) in simulation.particles.enumerated() {
                    self.move(index, position: p.position, rotation: p.rotation, scale: p.scale, opacity: p.opacity)
                }
                if done {
                    self.stop()
                    self.onFinish()
                }
            }
        }
        link = LoomScreenFrames.shared.link(maxFps: 0, tick)
        if let firstStep = simulation.firstStep { tick(firstStep) }
    }

    func add(size: CGSize, position: CGPoint) -> SimpleLayer {
        let sprite = SimpleLayer(frame: CGRect(origin: .zero, size: size))
        sprite.position = position
        sprites.append(sprite)
        surface.addSublayer(sprite)
        return sprite
    }

    func move(_ index: Int, position: CGPoint, rotation: Float, scale: CGFloat, opacity: Float) {
        let sprite = sprites[index]
        sprite.position = position
        sprite.setAffineTransform(rotation == 0 ? .init(scaleX: scale, y: scale) : .init(rotationAngle: CGFloat(rotation)))
        if sprite.opacity != opacity { sprite.opacity = opacity }
    }

    func stop() {
        link?.invalidate()
        link = nil
        onLayout = nil
    }
}
