import Colors
import InlineStickerLayer
import LoomCore
import LoomUI
import QuartzCore
import TelegramTheme
import XCTest

extension StarsEmitterPauseTests {
    private func emitters(_ layer: CALayer) -> [CAEmitterLayer] {
        let own = (layer as? CAEmitterLayer).map { [$0] } ?? []
        return own + (layer.sublayers ?? []).flatMap { emitters($0) }
    }

    private func sparkleRate(_ layer: CALayer) -> Float {
        emitters(layer).reduce(0) { total, emitter in
            total + emitter.birthRate * (emitter.emitterCells ?? []).reduce(0) { $0 + $1.birthRate }
        }
    }

    func testStarReactionChipDrawsItsSparkles() throws {
        let view = try starChip()
        let star = TelegramThemeHooks.shared.image(.starReactionParticle).precomposed(.white, scale: 2)
        view.theme = LoomTheme(colors: [:], isDark: false, images: { $0 == "theme:star_reaction_particle:white" ? star : nil })
        view.updateNow()
        let emitter = try XCTUnwrap(emitters(try XCTUnwrap(view.layer)).first), cell = try XCTUnwrap(emitter.emitterCells?.first)
        XCTAssertTrue(emitter.frame.size == CGSize(width: 68, height: 38) && emitter.emitterSize.width == 68 * 0.7 && emitter.emitterShape == .circle)
        XCTAssertTrue(cell.birthRate == 20 && cell.lifetime == 1.5 && cell.velocity == 10 && cell.contents != nil)
    }

    func testGiftStatusEmitterStopsWhenNotPlaying() {
        let stars = StarsEffectLayer()
        stars.update(color: PlatformColor(0xffcc00), size: CGSize(width: 25, height: 25))
        XCTAssertFalse(emitters(stars.layer).isEmpty)
        XCTAssertGreaterThan(sparkleRate(stars.layer), 0)
        stars.isPlaying = false
        XCTAssertEqual(sparkleRate(stars.layer), 0)
        stars.isPlaying = true
        XCTAssertGreaterThan(sparkleRate(stars.layer), 0)
    }
}
