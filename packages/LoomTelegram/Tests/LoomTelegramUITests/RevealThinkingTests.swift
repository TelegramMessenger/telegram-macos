import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class RevealThinkingTests: XCTestCase {
    private func makeView(_ source: String) throws -> LoomView { try drawnTestView(source, trust: .app) }

    private func layer(_ view: LoomView, _ id: String) throws -> CALayer {
        try XCTUnwrap(view.attachmentLayer(id: id))
    }

    func testRevealStepsThroughGlyphsOnCoreAnimation() throws {
        let view = try makeView(#"VStack { Text("hello world").keyframes(reveal: [2, 11], duration: 0.5).id("t") }"#)
        let text = try layer(view, "t")
        let mask = try XCTUnwrap(text.mask as? LoomRevealMask)
        let a = try XCTUnwrap(mask.animation(forKey: "loom.kf.reveal") as? CAKeyframeAnimation)
        XCTAssertEqual(a.keyPath, "path")
        XCTAssertEqual(a.calculationMode, .discrete)
        XCTAssertEqual(a.values?.count, 10)
        let full = try XCTUnwrap(mask.path?.boundingBoxOfPath)
        XCTAssertEqual(full.width, text.bounds.width, accuracy: 0.5)
        let passes = view.renderPasses
        CATransaction.flush()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(view.renderPasses, passes, "nothing runs on the main thread while it reveals")
    }

    func testRevealPathGrowsWithTheCharacterIndex() throws {
        let view = try makeView("""
        state reverse = false
        VStack { Text("hello world").keyframes(reveal: reverse ? [11, 0] : [0, 11], duration: 0.5).id("t") }
        """)
        let mask = try XCTUnwrap(try layer(view, "t").mask as? LoomRevealMask)
        let animation = try XCTUnwrap(mask.animation(forKey: "loom.kf.reveal") as? CAKeyframeAnimation)
        let paths = try XCTUnwrap(animation.values as? [CGPath])
        XCTAssertEqual(paths.count, 12)
        XCTAssertTrue(try XCTUnwrap(paths.first).isEmpty)
        let three = try XCTUnwrap(paths.dropFirst(3).first).boundingBoxOfPath.width
        let seven = try XCTUnwrap(paths.dropFirst(7).first).boundingBoxOfPath.width
        XCTAssertGreaterThan(three, 0)
        XCTAssertGreaterThan(seven, three)
        view.setAndUpdate("reverse", .bool(true))
        let back = try XCTUnwrap(try layer(view, "t").mask as? LoomRevealMask)
        let play = try XCTUnwrap(back.animation(forKey: "loom.kf.reveal") as? CAKeyframeAnimation)
        XCTAssertEqual(Array(try XCTUnwrap(play.values as? [CGPath]).reversed()), paths)
        XCTAssertEqual(back.path, paths.first)
    }

    func testRemovingTheRevealDropsTheMask() throws {
        let view = try makeView("""
        state on = true
        VStack { if on { Text("hello").keyframes(reveal: [0, 5], duration: 0.5).id("t") } else { Text("hello").id("t") } }
        """)
        XCTAssertTrue(try layer(view, "t").mask is LoomRevealMask)
        view.setAndUpdate("on", .bool(false))
        XCTAssertNil(try layer(view, "t").mask)
    }

    func testThinkingMaskSweepsAFullToSixtyPercentBand() throws {
        let view = try makeView(#"VStack { Rect().frame(width: 200, height: 20).background(.accent).mask(["value": "thinking", "period": 2]).id("r") }"#)
        let mask = try XCTUnwrap(try layer(view, "r").mask as? CAGradientLayer)
        let a = try XCTUnwrap(mask.animation(forKey: "sweep") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 2, accuracy: 1e-9)
        XCTAssertEqual(a.repeatCount, .infinity)
        let colors = try XCTUnwrap(mask.colors as? [CGColor])
        XCTAssertEqual(colors.map(\.alpha), [1, 0.6, 1])
    }

    func testThePendingMaskKeepsItsLegacyValues() throws {
        let view = try makeView(#"VStack { Rect().frame(width: 200, height: 20).background(.accent).mask("pending").id("r") }"#)
        let mask = try XCTUnwrap(try layer(view, "r").mask as? CAGradientLayer)
        let a = try XCTUnwrap(mask.animation(forKey: "sweep") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 1, accuracy: 1e-9)
        let colors = try XCTUnwrap(mask.colors as? [CGColor])
        XCTAssertEqual(colors[1].alpha, 0.3, accuracy: 1e-6)
    }
}
