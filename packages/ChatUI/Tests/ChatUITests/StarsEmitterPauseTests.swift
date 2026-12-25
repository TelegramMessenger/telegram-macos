import Colors
import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
@testable import LoomUI
import XCTest

final class StarsEmitterPauseTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    func starChip() throws -> LoomView {
        LoomView(document: try LoomScreenSource.bundled(id: "chat.history.drawn.reaction-flight", bundle: ChatUIResources.bundle).bundledDocument(),
                 initialState: ["chips": [["id": "stars", "x": 5, "y": 5, "w": 58, "h": 28, "ix": 6, "iw": 20, "stars": true]]],
                 frame: CGRect(x: 0, y: 0, width: 120, height: 60), trust: .app)
    }

    private func particles(_ runtime: LoomRuntime) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .particles { found.append($0) } }
        return found
    }

    func testStarReactionChipAsksForItsSparkles() throws {
        let view = try starChip()
        view.updateNow()
        let sparkles = try XCTUnwrap(particles(view.runtime).first), values = sparkles.style.particles
        let cell = LoomParticleCell(values, image: sparkles.style.image)
        XCTAssertEqual(view.rect(of: sparkles).size, CGSize(width: 68, height: 38))
        XCTAssertEqual(LoomParticles.area(values, in: CGSize(width: 68, height: 38)).size.width, 68 * 0.7, accuracy: 0.001)
        XCTAssertTrue(cell.birthRate == 20 && cell.lifetime == 1.5 && cell.velocity == 10 && cell.image == "theme:star_reaction_particle:white")
    }

    func testGiftStatusStarsAreBornOnlyWhilePlaying() throws {
        let stars = StarsEffectLayer()
        stars.update(color: PlatformColor(0xffcc00), size: CGSize(width: 25, height: 25))
        let host = try XCTUnwrap(stars.layer.sublayers?.lazy.compactMap { ($0 as? LoomLayerHostRootLayer)?.host }.first)
        func births() throws -> Double { LoomParticleCell(try XCTUnwrap(particles(host.runtime).first).style.particles, image: "").birthRate }
        XCTAssertGreaterThan(try births(), 0)
        stars.isPlaying = false
        XCTAssertEqual(try births(), 0)
        stars.isPlaying = true
        XCTAssertGreaterThan(try births(), 0)
    }
}
