import Foundation
import LoomCompiler
import LoomTelegram
import InputDataUI
import LoomCore
@testable import LoomUI
import XCTest
import ChatUI

final class StarsEmitterPauseTests: ChatUITestCase {
    func starChip() throws -> any LoomPageView {
        LoomPlatformView.openPage(document: try LoomScreenSource.bundled(id: "chat.history.drawn.reaction-flight", bundle: LoomChatRows.bundle).bundledDocument(),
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

    func giftStars() throws -> any LoomPageView {
        let source = """
        state playing = true
        StatusStars(base: "#FFCC00", side: 25, playing: playing)
        """
        return LoomPlatformView.openPage(document: try LoomCompiler.compile(source, prelude: LoomPrelude.telegram),
                        frame: CGRect(x: 0, y: 0, width: 25, height: 25), trust: .app)
    }

    func testGiftStatusStarsAreBornOnlyWhilePlaying() throws {
        let view = try giftStars()
        func births() throws -> Double { try XCTUnwrap(asked(view.runtime)["birthRate"]?.asDouble) }
        XCTAssertGreaterThan(try births(), 0)
        view.publish("playing", .bool(false)); view.updateNow()
        XCTAssertEqual(try births(), 0)
        view.publish("playing", .bool(true)); view.updateNow()
        XCTAssertGreaterThan(try births(), 0)
    }
}
