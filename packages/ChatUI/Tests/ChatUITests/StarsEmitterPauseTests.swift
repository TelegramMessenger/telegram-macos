import Colors
import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
@testable import LoomUI
import XCTest

final class StarsEmitterPauseTests: ChatUITestCase {
    func starChip() throws -> LoomView {
        LoomView(document: try LoomScreenSource.bundled(id: "chat.history.drawn.reaction-flight", bundle: ChatUIResources.bundle).bundledDocument(),
                 initialState: ["chips": [["id": "stars", "x": 5, "y": 5, "w": 58, "h": 28, "ix": 6, "iw": 20, "stars": true]]],
                 frame: CGRect(x: 0, y: 0, width: 120, height: 60), trust: .app)
    }

    private func particles(_ runtime: LoomRustSession) -> [Element] {
        var found: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .particles { found.append($0) } }
        return found
    }

    private func asked(_ runtime: LoomRustSession) throws -> LoomRecord {
        guard case let .record(values) = try XCTUnwrap(particles(runtime).first).style.particles else { return try XCTUnwrap(nil) }
        return values
    }

    func testStarReactionChipAsksForItsSparkles() throws {
        let view = try starChip()
        view.updateNow()
        let sparkles = try XCTUnwrap(particles(view.runtime).first), values = try asked(view.runtime)
        XCTAssertEqual(view.rect(of: sparkles).size, CGSize(width: 68, height: 38))
        XCTAssertEqual(try XCTUnwrap(values["width"]?.asDouble), 0.7, accuracy: 0.001)
        XCTAssertEqual(["birthRate", "lifetime", "velocity"].map { values[$0]?.asDouble }, [20, 1.5, 10])
        XCTAssertEqual(values["image"]?.text ?? sparkles.style.image, "theme:star_reaction_particle:white")
    }

    func testGiftStatusStarsAreBornOnlyWhilePlaying() throws {
        let stars = StarsEffectLayer()
        stars.update(color: PlatformColor(0xffcc00), size: CGSize(width: 25, height: 25))
        let host = try XCTUnwrap(stars.layer.sublayers?.lazy.compactMap { ($0 as? LoomLayerHostRootLayer)?.host }.first)
        func births() throws -> Double { try XCTUnwrap(asked(host.runtime)["birthRate"]?.asDouble) }
        XCTAssertGreaterThan(try births(), 0)
        stars.isPlaying = false
        XCTAssertEqual(try births(), 0)
        stars.isPlaying = true
        XCTAssertGreaterThan(try births(), 0)
    }
}
