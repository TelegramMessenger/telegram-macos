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
    let host = particleStage()
    guard let size = host.overlay(in: window) else { return }
    let palette: [UInt32] = [0x56CE6B, 0xCD89D0, 0x1E9AFF, 0xFF8724]
    let colors = palette.map { presentation.contentFilter.apply(PlatformColor($0)).cgColor }
    let star = stars ? TelegramThemeHooks.shared.image(.iconPeerPremium).cgImage : nil
    playBurst(.confetti, on: host, size: size, stars: stars) { particle in
        host.add(size: particle.size, position: particle.position, color: colors[particle.sprite % colors.count],
                 mask: particle.sprite < 4 ? star : nil, content: nil)
    }
}

private func playBurst(_ effect: BurstSimulation.Effect, on host: ParticleStage, size: CGSize, stars: Bool = false,
                       add: (BurstSimulation.Particle) -> Void) {
    var simulation = BurstSimulation(effect, size: size, stars: stars, reduceMotion: Platform.current.accessibility.reduceMotion,
                                     seed: UInt64.random(in: .min ... .max))
    simulation.particles.forEach(add)
    host.play(firstStep: simulation.firstStep) { [weak host] duration in
        guard let host else { return true }
        let done = simulation.advance(duration, reduceMotion: Platform.current.accessibility.reduceMotion)
        if simulation.hidden { host.layer.isHidden = true }
        for (index, p) in simulation.particles.enumerated() {
            host.updateSprite(index, position: p.position, rotation: p.rotation, scale: p.scale, opacity: p.opacity)
        }
        return done
    }
}

extension ParticleStage {
    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        onLayout = { [weak self] size in
            guard let self else { return }
            let sticker = SceneEffectsHooks.shared.inlineStickerContent(context, fileId, file)
            playBurst(.strike, on: self, size: size) { particle in
                self.add(size: particle.size, position: particle.position, color: nil, mask: nil, content: sticker)
            }
        }
    }
}
