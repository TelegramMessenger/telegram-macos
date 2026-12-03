import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ColorStripTests: XCTestCase {
    static let legacyBehaviour = [
        "a 38 pt band, grayBackground with border lines at top and bottom, none when transparent: testBandAndTransparent",
        "30 pt swatches 5 pt apart from x 10, y 4; the selected one ringed by a 26 pt circle with a 2 pt border: testLayoutMatchesTheLegacyColourBand",
        "the hex field starts 10 pt after the swatches, is 30 pt tall and takes the width up to 10 pt from the right, or up to the add button with fewer than 4 colours: testLayoutMatchesTheLegacyColourBand, testAddButtonGoesAtFourColours",
        "a click on a swatch selects it, the close button removes the selected colour, the add button adds one, typing reports the text: testClicksEmitTheLegacyActions",
        "swatches and the ring appear and leave with animateScaleSpring(bounce: false) from and to 0.1 and a 0.2 s easeOut fade; the ring keeps its spring (removeOnCompletion: false): testSoftGrowIsTheNonBounceSpring, testSoftGrowHoldKeepsTheEndValue, testSoftShrinkLeavesToATenth",
        "layout changes move over 0.2 s easeInOut: testAddButtonGoesAtFourColours",
    ]

    func make(_ colors: [String], selected: Int = 0, add: Bool = true, transparent: Bool = false, width: CGFloat = 350) throws -> (NSWindow, LoomView) {
        let list = "[" + colors.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
        let doc = try LoomCompiler.compile("""
        state colors = \(list)
        state selected = \(selected)
        state hex = ""
        state seen = []
        on select(id, i) { seen = seen + ["select " + str(i)] }
        on add(id) { seen = seen + ["add"] }
        on remove(id) { seen = seen + ["remove"] }
        on hex(id, text) { seen = seen + ["hex " + text] }
        VStack(spacing: 0, alignment: .leading) { ColorStrip(colors: colors, selected: selected, hex: $hex, add: \(add), transparent: \(transparent), id: "strip").frame(width: \(Int(width))) }
        """, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 38), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: width, height: 38), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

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

    func click(_ view: LoomView, _ p: CGPoint) {
        let flipped = view.isFlipped ? p : CGPoint(x: p.x, y: view.bounds.height - p.y)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with: type, location: view.convert(flipped, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            if type == .leftMouseDown { view.mouseDown(with: e) } else { view.mouseUp(with: e) }
        }
    }

    func seen(_ view: LoomView) -> [String] {
        view.runtime.value(of: "seen")?.asList?.compactMap(\.asString) ?? []
    }

    func testLayoutMatchesTheLegacyColourBand() throws {
        let (w, view) = try make(["#2481cc", "#ff8800", "#40c040"], selected: 1)
        defer { w.close() }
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
        let (w, view) = try make(["#2481cc", "#ff8800", "#40c040"], selected: 2)
        defer { w.close() }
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
        let (w, view) = try make(["#2481cc"], add: false)
        defer { w.close() }
        XCTAssertEqual(frames(view, width: 350, height: 1).map(\.minY), [0, 37])
        let (w2, clear) = try make(["#2481cc"], add: false, transparent: true)
        defer { w2.close() }
        XCTAssertTrue(frames(clear, width: 350, height: 1).isEmpty)
    }

    func testClicksEmitTheLegacyActions() throws {
        for (p, expected) in [(CGPoint(x: 60, y: 19), "select 1"), (CGPoint(x: 325, y: 19), "add"), (CGPoint(x: 280, y: 19), "remove")] {
            let (w, view) = try make(["#2481cc", "#ff8800"], selected: 0)
            click(view, p)
            XCTAssertEqual(seen(view), [expected])
            w.close()
        }
        let (w, view) = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { w.close() }
        let field = try XCTUnwrap(view.element(id: "strip.hex"))
        XCTAssertEqual(field.style.limit, 7)
        XCTAssertEqual(field.style.allow, "[#0-9a-fA-F]")
    }

    func testSoftGrowIsTheNonBounceSpring() throws {
        let (w, view) = try make(["#2481cc"], add: false)
        defer { w.close() }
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
        let (w, view) = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { w.close() }
        view.runtime.set("selected", .int(1))
        view.updateNow()
        let ring = try XCTUnwrap(allLayers(view).first { $0.frame.size == CGSize(width: 26, height: 26) && $0.animation(forKey: "appear") != nil })
        let scale = try XCTUnwrap(ring.animation(forKey: "appear") as? CASpringAnimation)
        XCTAssertFalse(scale.isRemovedOnCompletion)
        XCTAssertEqual(scale.fillMode, .forwards)
    }

    func testSoftShrinkLeavesToATenth() throws {
        let (w, view) = try make(["#2481cc", "#ff8800"], selected: 0)
        defer { w.close() }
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

    func testColorStripIsFreed() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let (w, view) = try make(["#2481cc", "#ff8800"], selected: 0)
            view.runtime.set("selected", .int(1))
            view.updateNow()
            weakView = view
            w.contentView = nil
            w.close()
        }
        let deadline = Date().addingTimeInterval(1.5)
        while weakView != nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView, "LoomView leaked")
    }
}
