import Foundation
import PlatformServices
import LoomAppKit
import Colors
import TelegramCore
import TelegramContext
import TelegramTheme

public func PlayConfetti(for window: Window, playEffect _: Bool = false, stars: Bool = false) {
    guard !Platform.current.accessibility.reduceMotion else { return }
    let host = LoomParticleHost()
    guard let size = host.overlay(in: window) else { return }
    let palette: [UInt32] = [0x56CE6B, 0xCD89D0, 0x1E9AFF, 0xFF8724]
    let colors = palette.map { presentation.contentFilter.apply(PlatformColor($0)).cgColor }
    let star = stars ? TelegramThemeHooks.shared.image(.iconPeerPremium).cgImage : nil
    playBurst(.confetti, on: host, size: size, stars: stars) { particle in
        host.add(size: particle.size, position: particle.position, color: colors[particle.sprite % colors.count],
                 mask: particle.sprite < 4 ? star : nil)
    }
}

private func playBurst(_ effect: BurstSimulation.Effect, on host: LoomParticleHost, size: CGSize, stars: Bool = false,
                       add: (BurstSimulation.Particle) -> Void) {
    var simulation = BurstSimulation(effect, size: size, stars: stars, reduceMotion: Platform.current.accessibility.reduceMotion,
                                     seed: UInt64.random(in: .min ... .max))
    simulation.particles.forEach(add)
    host.play(firstStep: effect == .strike && !simulation.hidden ? 1.0 / 60 : nil) { host, duration in
        let done = simulation.advance(duration, boundsHeight: size.height, frameHeight: size.height,
                                      reduceMotion: Platform.current.accessibility.reduceMotion)
        if simulation.hidden { host.layer.isHidden = true }
        for (index, p) in simulation.particles.enumerated() {
            host.updateSprite(index, position: p.position, rotation: p.rotation, scale: p.scale, opacity: p.opacity)
        }
        return done
    }
}

extension LoomParticleHost {
    func prepare(context: any AccountContextProtocol, fileId: Int64, file: TelegramMediaFile?) {
        onLayout = { [weak self] size in
            guard let self else { return }
            let sticker = SceneEffectsHooks.shared.inlineStickerContent(context, fileId, file)
            playBurst(.strike, on: self, size: size) { particle in
                self.add(size: particle.size, position: particle.position, content: sticker)
            }
        }
    }
}
