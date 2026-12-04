import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI

final class ShimmerTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, size: NSSize = NSSize(width: 400, height: 200)) throws -> LoomView {
        var lines = source.components(separatedBy: "\n")
        let body = lines.removeLast()
        let wrapped = (lines + ["VStack(spacing: 0) { \(body) Spacer() }"]).joined(separator: "\n")
        let doc = try LoomCompiler.compile(wrapped, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(origin: .zero, size: size))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func band(_ view: LoomView, _ id: String) throws -> LoomShimmerBandLayer {
        let l = try layer(view, id)
        if let direct = l.sublayers?.first(where: { $0 is LoomShimmerBandLayer }) as? LoomShimmerBandLayer { return direct }
        let container = try XCTUnwrap(l.sublayers?.first(where: { $0 is LoomShimmerLayer }) as? LoomShimmerLayer)
        return container.band
    }

    func testBlockSweepsItsOwnWidthPhaseLocked() throws {
        let view = try makeView("ShimmerBlock().frame(width: 200, height: 24).id(\"s\")")
        let l = try layer(view, "s")
        let b = try band(view, "s")
        XCTAssertTrue(b.superlayer === l)
        XCTAssertEqual(l.backgroundColor, LoomTheme.rgb(0x748391, 0.2))
        XCTAssertEqual(l.cornerRadius, 0)
        XCTAssertNotNil(l.mask as? LoomShimmerCornerMask)
        XCTAssertEqual(b.frame, CGRect(x: -320, y: 0, width: 320, height: 24))
        let a = try XCTUnwrap(b.animation(forKey: LoomShimmer.animationKey) as? CABasicAnimation)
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
        let a = try XCTUnwrap(b.animation(forKey: LoomShimmer.animationKey) as? CABasicAnimation)
        XCTAssertEqual(a.keyPath, "position.y")
        XCTAssertEqual(a.toValue as? CGFloat, 460)
    }

    func testGlareIsOneRepeatingGroupWithoutTimers() throws {
        let view = try makeView("ZStack { Glare().id(\"s\") }.frame(width: 240, height: 40).background(.accent).cornerRadius(20).clip()")
        let l = try layer(view, "s")
        XCTAssertNil(l.mask)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(l.backgroundColor?.alpha, 0)
        let g = try XCTUnwrap(try band(view, "s").animation(forKey: LoomShimmer.animationKey) as? CAAnimationGroup)
        XCTAssertEqual(g.duration, 2)
        XCTAssertEqual(g.repeatCount, .infinity)
        let a = try XCTUnwrap(g.animations?.first as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.7)
        XCTAssertEqual(a.toValue as? CGFloat, 560)
    }

    func testContinuousCornersClipWithCoreAnimation() throws {
        let view = try makeView("Glare(radius: 20, curve: \"continuous\").frame(width: 240, height: 40).id(\"s\")")
        let l = try layer(view, "s")
        XCTAssertNil(l.mask)
        XCTAssertTrue(l.masksToBounds)
        XCTAssertEqual(l.cornerRadius, 20)
        XCTAssertEqual(l.cornerCurve, .continuous)
    }

    func testOutsideColourCutsTheCornersAndClearDoesNotRound() throws {
        let view = try makeView("VStack { ShimmerBlock(background: \"#00000099\").frame(width: 200, height: 13).id(\"a\") ShimmerBlock(background: \"clear\").frame(width: 200, height: 24).id(\"b\") }")
        let a = try layer(view, "a")
        XCTAssertNil(a.mask)
        XCTAssertEqual(a.cornerRadius, 0)
        let outside = try XCTUnwrap(try band(view, "a").outside)
        XCTAssertEqual(outside.frame, a.bounds)
        XCTAssertTrue(a.sublayers?.last === outside)
        let b = try layer(view, "b")
        XCTAssertNil(b.mask)
        XCTAssertNil(try band(view, "b").outside)
        XCTAssertEqual(b.cornerRadius, 0)
        XCTAssertTrue(b.masksToBounds)
    }

    func testContainerHostsTheShimmerBelowItsChildren() throws {
        let view = try makeView("ZStack { Text(\"a\") }.frame(width: 200, height: 24).cornerRadius(4).gradient(type: \"shimmer\", colors: [\"#74839133\", \"#748391@0.35\"]).id(\"s\")")
        let l = try layer(view, "s")
        let container = try XCTUnwrap(l.sublayers?.first as? LoomShimmerLayer)
        XCTAssertEqual(container.frame, l.bounds)
        XCTAssertNotNil(container.mask as? LoomShimmerCornerMask)
        XCTAssertNil(l.mask)
        XCTAssertNotNil(container.band.animation(forKey: LoomShimmer.animationKey))
    }

    func testUnchangedUpdateKeepsTheRunningAnimationAndResizeRestartsIt() throws {
        let view = try makeView("state w = 200\nShimmerBlock().frame(width: w, height: 24).id(\"s\")")
        let b = try band(view, "s")
        let first = b.animation(forKey: LoomShimmer.animationKey)
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertTrue(b.animation(forKey: LoomShimmer.animationKey) === first)
        view.runtime.set("w", .int(300))
        view.updateNow()
        let a = try XCTUnwrap(try band(view, "s").animation(forKey: LoomShimmer.animationKey) as? CABasicAnimation)
        XCTAssertEqual(a.toValue as? CGFloat, 620)
        XCTAssertEqual((try layer(view, "s").mask)?.frame.width, 300)
    }

    func testRemovingTheShimmerDropsItsLayers() throws {
        let view = try makeView("state on = true\nRect().cornerRadius(4).gradient(type: on ? \"shimmer\" : nil, colors: [\"#748391@0.2\", \"#748391@0.35\"], outside: \"#000000\").frame(width: 100, height: 20).id(\"s\")")
        XCTAssertNotNil(try? band(view, "s"))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let l = try layer(view, "s")
        XCTAssertNil(l.sublayers?.first(where: { $0 is LoomShimmerBandLayer || $0 is LoomShimmerOutsideLayer || $0 is LoomShimmerLayer }))
        XCTAssertNil(l.mask)
    }
}
