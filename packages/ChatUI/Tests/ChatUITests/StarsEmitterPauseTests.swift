import XCTest
import QuartzCore
import SceneEffects
import InlineStickerLayer

final class StarsEmitterPauseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func emitters(_ layer: CALayer) -> [CAEmitterLayer] {
        let own = (layer as? CAEmitterLayer).map { [$0] } ?? []
        return own + (layer.sublayers ?? []).flatMap { emitters($0) }
    }

    private func sparkleRate(_ layer: CALayer) -> Float {
        emitters(layer).reduce(0) { total, emitter in
            total + emitter.birthRate * (emitter.emitterCells ?? []).reduce(0) { $0 + $1.birthRate }
        }
    }

    func testStarReactionEmitterStopsWhenNotPlaying() {
        let layer = StarsButtonEffectLayer()
        layer.update(size: CGSize(width: 40, height: 30))
        XCTAssertEqual(layer.emitterLayer.birthRate, 1)
        layer.isPlaying = false
        XCTAssertEqual(layer.emitterLayer.birthRate, 0)
        layer.isPlaying = true
        XCTAssertEqual(layer.emitterLayer.birthRate, 1)
    }

    func testGiftStatusEmitterStopsWhenNotPlaying() {
        let stars = StarsEffectLayer()
        stars.update(color: .systemYellow, size: CGSize(width: 25, height: 25))
        XCTAssertFalse(emitters(stars.layer).isEmpty)
        XCTAssertGreaterThan(sparkleRate(stars.layer), 0)
        stars.isPlaying = false
        XCTAssertEqual(sparkleRate(stars.layer), 0)
        stars.isPlaying = true
        XCTAssertGreaterThan(sparkleRate(stars.layer), 0)
    }
}
