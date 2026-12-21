import AppKit
import ChatDrawnRows
import SceneEffects
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testStarsFlightViewportGateRetainsTheConfiguredEmitter() throws {
        UITestBootstrap.install()
        let recipe = try XCTUnwrap(ChatLoomReactionFlight.starsEffectConfiguration)
        let hosted = ChatLoomReactionFlight.makeStarsEffect()
        let effect = hosted.effect
        let size = CGSize(width: 68, height: 38)
        effect.update(size: size)
        let emitter = effect.emitterLayer
        let cell = try XCTUnwrap(emitter.emitterCells?.first)
        let seed = emitter.seed
        let beginTime = emitter.beginTime
        XCTAssertTrue(hosted.playsMedia)
        XCTAssertEqual(cell.birthRate, recipe.birthRate)
        XCTAssertEqual(cell.lifetime, recipe.lifetime)
        XCTAssertEqual(emitter.frame.size, size)
        XCTAssertEqual(emitter.birthRate, 0)

        hosted.setPlayable(true)
        XCTAssertEqual(emitter.birthRate, recipe.layerBirthRate)
        hosted.setPlayable(false)
        XCTAssertEqual(emitter.birthRate, 0)
        effect.update(size: CGSize(width: 74, height: 38))
        hosted.setPlayable(true)

        XCTAssertEqual(emitter.birthRate, recipe.layerBirthRate)
        XCTAssertTrue(emitter.emitterCells?.first === cell)
        XCTAssertEqual(emitter.seed, seed)
        XCTAssertEqual(emitter.beginTime, beginTime)
    }
}
