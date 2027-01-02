import XCTest
@testable import LoomCore
@testable import LoomUI

final class ShimmerTests: WindowTestCase {
    override func tearDown() {
        closeTestWindows(detach: true)
        super.tearDown()
    }

    private func makeView(_ source: String, size: CGSize = CGSize(width: 400, height: 200)) throws -> any LoomPageView {
        var lines = source.components(separatedBy: "\n")
        let body = lines.removeLast()
        let wrapped = (lines + ["VStack(spacing: 0) { \(body) Spacer() }"]).joined(separator: "\n")
        return try mountTestView(testView(wrapped, size.width, size.height, context: plainContext()), windows: &windows)
    }

    private func band(_ view: any LoomPageView, _ id: String) throws -> CALayer {
        try XCTUnwrap(paintLayers(view, id).first { $0.animation(forKey: "shimmer") != nil })
    }

    private func surface(_ view: any LoomPageView, _ id: String) throws -> CALayer { try XCTUnwrap(band(view, id).superlayer) }

    func testBlockSweepsItsOwnWidthPhaseLocked() throws {
        let view = try makeView("ShimmerBlock().frame(width: 200, height: 24).id(\"s\")")
        let l = try surface(view, "s")
        let b = try band(view, "s")
        XCTAssertTrue(b.superlayer === l)
        XCTAssertEqual(l.backgroundColor, LoomTheme.rgb(0x748391, 0.2))
        XCTAssertEqual(l.cornerRadius, 0)
        XCTAssertNotNil(l.mask?.contents.map { $0 as! CGImage })
        XCTAssertEqual(b.frame, CGRect(x: -320, y: 0, width: 320, height: 24))
        let a = try XCTUnwrap(b.animation(forKey: "shimmer") as? CABasicAnimation)
        XCTAssertEqual(a.keyPath, "position.x")
        XCTAssertEqual(a.toValue as? CGFloat, 520)
        XCTAssertEqual(a.duration, 1.5)
        XCTAssertEqual(a.beginTime, 1)
        XCTAssertEqual(a.repeatCount, .infinity)
        XCTAssertTrue(a.isAdditive)
        let image = try XCTUnwrap(b.contents.map { $0 as! CGImage })
        XCTAssertEqual(image.width, 320)
        XCTAssertEqual(image.height, 16)
    }

    func testSharedSweepCrossesTheWholeArea() throws {
        let view = try makeView("ShimmerBlock(vertical: true, within: [400, 210], at: [70, 30]).frame(width: 60, height: 8).id(\"s\")")
        let b = try band(view, "s")
        XCTAssertEqual(b.frame, CGRect(x: -70, y: -280, width: 400, height: 250))
        let a = try XCTUnwrap(b.animation(forKey: "shimmer") as? CABasicAnimation)
        XCTAssertEqual(a.keyPath, "position.y")
        XCTAssertEqual(a.toValue as? CGFloat, 460)
    }

    func testGlareIsOneRepeatingGroupWithoutTimers() throws {
        let view = try makeView("ZStack { Glare().id(\"s\") }.frame(width: 240, height: 40).background(.accent).cornerRadius(20).clip()")
        let l = try surface(view, "s")
        XCTAssertNil(l.mask)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(l.backgroundColor?.alpha, 0)
        let g = try XCTUnwrap(try band(view, "s").animation(forKey: "shimmer") as? CAAnimationGroup)
        XCTAssertEqual(g.duration, 2)
        XCTAssertEqual(g.repeatCount, .infinity)
        let a = try XCTUnwrap(g.animations?.first as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.7)
        XCTAssertEqual(a.toValue as? CGFloat, 560)
    }

    func testContinuousCornersClipWithCoreAnimation() throws {
        let view = try makeView("Glare(radius: 20, curve: \"continuous\").frame(width: 240, height: 40).id(\"s\")")
        let l = try surface(view, "s")
        XCTAssertNil(l.mask)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(l.cornerRadius, 20)
        XCTAssertEqual(l.cornerCurve, .continuous)
    }

    func testOutsideColourCutsTheCornersAndClearDoesNotRound() throws {
        let view = try makeView("VStack { ShimmerBlock(background: \"#00000099\").frame(width: 200, height: 13).id(\"a\") ShimmerBlock(background: \"clear\").frame(width: 200, height: 24).id(\"b\") }")
        let a = try surface(view, "a")
        XCTAssertNil(a.mask)
        XCTAssertEqual(a.cornerRadius, 0)
        let outside = try XCTUnwrap(paintLayers(view, "a").first { $0 is CAShapeLayer })
        XCTAssertEqual(outside.frame, a.frame)
        XCTAssertTrue(view.attachmentLayers(id: "a").last === outside)
        let b = try surface(view, "b")
        XCTAssertNil(b.mask)
        XCTAssertNil(paintLayers(view, "b").first { $0 is CAShapeLayer })
        XCTAssertEqual(b.cornerRadius, 0)
        XCTAssertTrue(b.masksToBounds)
    }

    func testContainerHostsTheShimmerBelowItsChildren() throws {
        let view = try makeView("ZStack { Text(\"a\") }.frame(width: 200, height: 24).cornerRadius(4).gradient(type: \"shimmer\", colors: [\"#74839133\", \"#748391@0.35\"]).id(\"s\")")
        let container = try surface(view, "s")
        let l = try XCTUnwrap(container.superlayer)
        XCTAssertEqual(container.frame, view.rect(of: try XCTUnwrap(view.element(withId: "s"))))
        XCTAssertTrue(view.attachmentLayers(id: "s").first === container)
        XCTAssertGreaterThan(view.attachmentLayers(id: "s").count, 1)
        XCTAssertNotNil(container.mask?.contents.map { $0 as! CGImage })
        XCTAssertNil(l.mask)
        XCTAssertNotNil(try band(view, "s").animation(forKey: "shimmer"))
    }

    func testUnchangedUpdateKeepsTheRunningAnimationAndResizeRestartsIt() throws {
        let view = try makeView("state w = 200\nShimmerBlock().frame(width: w, height: 24).id(\"s\")")
        let b = try band(view, "s")
        let first = b.animation(forKey: "shimmer")
        view.setAndUpdate("w", .int(200))
        XCTAssertTrue(b.animation(forKey: "shimmer") === first)
        view.setAndUpdate("w", .int(300))
        let a = try XCTUnwrap(try band(view, "s").animation(forKey: "shimmer") as? CABasicAnimation)
        XCTAssertEqual(a.toValue as? CGFloat, 620)
        XCTAssertEqual((try surface(view, "s").mask)?.frame.width, 300)
    }

    func testRemovingTheShimmerDropsItsLayers() throws {
        let view = try makeView("state on = true\nRect().cornerRadius(4).gradient(type: on ? \"shimmer\" : nil, colors: [\"#748391@0.2\", \"#748391@0.35\"], outside: \"#000000\").frame(width: 100, height: 20).id(\"s\")")
        let shimmer = try surface(view, "s")
        XCTAssertNotNil(try band(view, "s"))
        view.setAndUpdate("on", .bool(false))
        XCTAssertNil(shimmer.superlayer)
        let remaining = paintLayers(view, "s")
        XCTAssertNil(remaining.first { $0.animation(forKey: "shimmer") != nil || $0 is CAShapeLayer || $0.contents != nil })
        XCTAssertNil(remaining.first { $0.mask != nil })
    }
}
