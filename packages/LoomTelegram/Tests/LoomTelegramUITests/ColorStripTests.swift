import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

extension ColorStripTests {
    static let legacyBehaviour = [
        "a 38 pt band, grayBackground with border lines at top and bottom, none when transparent: testBandAndTransparent",
        "30 pt swatches 5 pt apart from x 10, y 4; the selected one ringed by a 26 pt circle with a 2 pt border: testLayoutMatchesTheLegacyColourBand",
        "the hex field starts 10 pt after the swatches, is 30 pt tall and takes the width up to 10 pt from the right, or up to the add button with fewer than 4 colours: testLayoutMatchesTheLegacyColourBand, testAddButtonGoesAtFourColours",
        "a click on a swatch selects it, the close button removes the selected colour, the add button adds one, typing reports the text: testClicksEmitTheLegacyActions",
        "swatches and the ring appear and leave with animateScaleSpring(bounce: false) from and to 0.1 and a 0.2 s easeOut fade; the ring keeps its spring (removeOnCompletion: false): testSoftGrowIsTheNonBounceSpring, testSoftGrowHoldKeepsTheEndValue, testSoftShrinkLeavesToATenth",
        "layout changes move over 0.2 s easeInOut: testAddButtonGoesAtFourColours",
    ]

    func frames(_ view: LoomView, width: CGFloat, height: CGFloat) -> [CGRect] {
        var out: [CGRect] = []
        func visit(_ l: CALayer, _ origin: CGPoint) {
            if l.isHidden || l.opacity == 0 { return }
            let f = CGRect(x: origin.x + l.frame.minX, y: origin.y + l.frame.minY, width: l.frame.width, height: l.frame.height)
            if f.width == width && f.height == height { out.append(f) }
            for s in l.sublayers ?? [] { visit(s, f.origin) }
        }
        for s in view.layer?.sublayers ?? [] { visit(s, .zero) }
        return out.sorted { $0.minX < $1.minX }
    }

    func testLayoutMatchesTheLegacyColourBand() throws {
        let view = try make(["#2481cc", "#ff8800", "#40c040"], selected: 1)
        defer { closeLastTestWindow() }
        let swatches = frames(view, width: 30, height: 30).filter { $0.minY == 4 && $0.maxX <= 110 }
        XCTAssertEqual(swatches.map(\.minX), [10, 45, 80])
        let ring = try XCTUnwrap(frames(view, width: 26, height: 26).first)
        XCTAssertEqual(ring, CGRect(x: 47, y: 6, width: 26, height: 26))
        let fieldLayer = try XCTUnwrap(view.element(id: "strip.hex")?.parent?.parent?.renderObject as? LoomLayer)
        let field = fieldLayer.convert(fieldLayer.bounds, to: view.layer)
        XCTAssertEqual(field, CGRect(x: 120, y: 4, width: 350 - 100 - 30 - 40, height: 30))
        XCTAssertTrue(frames(view, width: 30, height: 30).contains { $0.minX == 310 && $0.minY == 4 }, "add button 10 pt from the right")
    }

    func testAddButtonGoesAtFourColours() throws {
        let view = try make(["#2481cc", "#ff8800", "#40c040"], selected: 2)
        defer { closeLastTestWindow() }
        view.runtime.set("colors", .list(["#2481cc", "#ff8800", "#40c040", "#ff3399"].map { .string($0) }))
        view.runtime.set("selected", .int(3))
        view.updateNow()
        XCTAssertNotNil(frames(view, width: 350 - 135 - 30, height: 30).first, "the field takes the add button's place")
        XCTAssertFalse(frames(view, width: 30, height: 30).contains { $0.minX == 310 })
        XCTAssertTrue(frames(view, width: 30, height: 30).contains { $0.minX == 305 }, "close button 5 pt inside the field's right end")
        let field = try XCTUnwrap(view.element(id: "strip.hex")?.parent?.parent?.renderObject as? LoomLayer)
        let move = try XCTUnwrap(field.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertEqual(move.duration, 0.2)
        XCTAssertEqual(move.timingFunction, CAMediaTimingFunction(name: .easeInEaseOut))
    }

    func testBandAndTransparent() throws {
        let view = try make(["#2481cc"], add: false)
        defer { closeLastTestWindow() }
        XCTAssertEqual(frames(view, width: 350, height: 1).map(\.minY), [0, 37])
        let clear = try make(["#2481cc"], add: false, transparent: true)
        defer { closeLastTestWindow() }
        XCTAssertTrue(frames(clear, width: 350, height: 1).isEmpty)
    }

    func testSoftGrowIsTheNonBounceSpring() throws {
        let view = try make(["#2481cc"], add: false)
        defer { closeLastTestWindow() }
        view.runtime.set("colors", .list(["#2481cc", "#ff8800"].map { .string($0) }))
        view.updateNow()
        let swatch = try XCTUnwrap(frames(view, width: 30, height: 30).first { $0.minX == 45 })
        _ = swatch
        let layers = allLayers(view).filter { $0.frame.size == CGSize(width: 30, height: 30) && $0.animation(forKey: "appear") != nil }
        let scale = try XCTUnwrap(layers.first?.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertEqual(scale.keyPath, "transform.scale")
        XCTAssertEqual(scale.mass, 3)
        XCTAssertEqual(scale.stiffness, 1000)
        XCTAssertEqual(scale.damping, 500)
        XCTAssertEqual(scale.duration, 0.5)
        XCTAssertEqual(scale.speed, Float(0.5 / 0.3), accuracy: 0.0001)
        XCTAssertEqual(scale.fromValue as? CGFloat, 0.1)
        XCTAssertTrue(scale.isRemovedOnCompletion)
        let fade = try XCTUnwrap(layers.first?.animation(forKey: "appearOpacity") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func testSoftGrowHoldKeepsTheEndValue() throws {
        let view = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { closeLastTestWindow() }
        view.runtime.set("selected", .int(1))
        view.updateNow()
        let ring = try XCTUnwrap(allLayers(view).first { $0.frame.size == CGSize(width: 26, height: 26) && $0.animation(forKey: "appear") != nil })
        let scale = try XCTUnwrap(ring.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertFalse(scale.isRemovedOnCompletion)
        XCTAssertEqual(scale.fillMode, .forwards)
    }

    func testSoftShrinkLeavesToATenth() throws {
        let view = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { closeLastTestWindow() }
        view.runtime.set("colors", .list([.string("#2481cc")]))
        view.updateNow()
        let leaving = try XCTUnwrap(allLayers(view).first { $0.animation(forKey: "retireScale") != nil && $0.frame.size == CGSize(width: 30, height: 30) })
        let scale = try XCTUnwrap(leaving.animation(forKey: "retireScale") as? CASpringAnimation)
        XCTAssertEqual(scale.toValue as? CGFloat, 0.1)
        XCTAssertEqual(scale.damping, 500)
        let fade = try XCTUnwrap(leaving.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(fade.duration, 0.2)
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func allLayers(_ view: LoomView) -> [CALayer] {
        var out: [CALayer] = []
        func visit(_ l: CALayer) { out.append(l); (l.sublayers ?? []).forEach(visit) }
        view.layer.map(visit)
        return out
    }
}
