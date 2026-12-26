import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class HostedGlassTests: XCTestCase {
    final class FakeGlass: LoomHostedGlass {
        let view = NSView()
        var specs: [LoomGlassSpec] = []
        var sizes: [CGSize] = []
        var transitions: [LoomGlassTransition?] = []
        init() { view.wantsLayer = true }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
            specs.append(spec); sizes.append(size); transitions.append(transition)
            view.frame = CGRect(origin: .zero, size: size)
        }
    }

    private var windows: [NSWindow] = []
    private var made: [FakeGlass] = []

    override func tearDown() { windows.forEach { $0.close() }; windows = []; made = []; super.tearDown() }

    private func makeView(_ source: String, factory: Bool = true) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        if factory { context.makeGlass = { [unowned self] _ in let g = FakeGlass(); self.made.append(g); return g } }
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = view; windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, id: String) -> Element? { view.element(id: id) }
    private func slot(_ view: LoomView, _ id: String) throws -> LoomHostedGlassSlot {
        try XCTUnwrap((element(view, id: id)?.renderObject as? LoomLayer)?.surface?.hostedGlass)
    }
    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testPlacementClippingPinningHitTestingAndSpecs() throws {
        let view = try makeView("VStack { ZStack { Text(\"Hi\") }.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer), sl = try slot(view, "g")
        XCTAssertNil(layer.surface?.glass)
        let host = try XCTUnwrap(made[0].view.superview)
        XCTAssertTrue(host.superview === view && host.layer === sl.layer && layer.sublayers?.first === sl.layer)
        XCTAssertEqual(made[0].sizes.last, CGSize(width: 120, height: 40))
        XCTAssertTrue(view.hitTest(NSPoint(x: 10, y: 10)) === view)

        let other = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10)); other.wantsLayer = true
        view.addSubview(other)
        let pinned = try XCTUnwrap(sl.layer)
        view.layer?.sublayers = (view.layer?.sublayers ?? []) + [pinned]
        view.layer?.addSublayer(pinned); view.layer?.insertSublayer(pinned, at: 0)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        XCTAssertTrue(sl.layer?.superlayer === layer && other.superview === view)

        let clipped = try makeView("VStack { ZStack { Text(\"Hi\") }.frame(width: 154, height: 40).glass(radius: 20, clip: true).id(\"c\") ImageButton(image: \"x\", width: 40, height: 40).glass(radius: 999).id(\"b\") }")
        let cl = try XCTUnwrap(element(clipped, id: "c")?.renderObject as? LoomLayer), ch = try XCTUnwrap(cl.surface?.hostedGlass?.layer)
        XCTAssertTrue(ch.masksToBounds && ch.cornerRadius == 20 && !cl.masksToBounds)
        XCTAssertFalse(try XCTUnwrap(slot(clipped, "b").layer).masksToBounds)

        made = []
        let specV = try makeView("state t = 0\nVStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 15, tint: t == 0 ? nil : \"#ff0000\", tintAlpha: t == 0 ? 0.4 : 0.5, appearance: t == 0 ? nil : \"dark\", shadow: false).id(\"g\") }")
        let s1 = try XCTUnwrap(made.last?.specs.last)
        XCTAssertTrue(s1.radius == 15 && s1.tint == nil && s1.appearance == nil && !s1.shadow && s1.border)
        specV.runtime.set("t", .int(1)); specV.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made.last?.specs.last?.appearance, "dark")

        made = []
        let ft = try makeView("state t = [0.2607, 0.5593, 1.0]\nVStack { ZStack {}.frame(width: 54, height: 54).glass(radius: 27, tint: t, tintAlpha: 0.84).id(\"g\") }")
        let c1 = try XCTUnwrap(made.last?.specs.last?.tint?.components)
        XCTAssertEqual(c1[0], 0.2607, accuracy: 0.000001)
        XCTAssertEqual(c1[3], 0.84, accuracy: 0.000001)
        ft.runtime.set("t", .list([.double(0.1), .double(0.2), .double(0.3), .double(0.5)])); ft.updateNow()
        XCTAssertEqual(try XCTUnwrap(made.last?.specs.last?.tint?.components)[2], 0.3, accuracy: 0.000001)

        let noFac = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }", factory: false)
        let nl = try XCTUnwrap(element(noFac, id: "g")?.renderObject as? LoomLayer)
        XCTAssertTrue(nl.surface?.hostedGlass == nil && nl.surface?.glass != nil)
        XCTAssertEqual(Renderer.glassTint(LoomGlassSpecPolicy(["tint": [0.25, 0.5, 0.75]], cornerRadius: 0, darkTheme: false, backgroundLightness: 1), theme: .light)?.components ?? [], [0.25, 0.5, 0.75, 1])

        made = []
        let chrome = try makeView("VStack { ZStack {}.frame(width: 36, height: 36).glass(radius: 999, appearance: \"chrome\").id(\"g\") }")
        XCTAssertEqual(made.last?.specs.last?.appearance, "light")
        chrome.theme = .dark; chrome.updateNow()
        XCTAssertEqual(made.last?.specs.last?.appearance, "dark")
    }

    func testResizeMaskPoolingLazyRowsThemeAndRelease() throws {
        let rv = try makeView("state w = 120\nVStack { ZStack {}.frame(width: w, height: 40).glass(radius: 999).animation(duration: 0.3, curve: \"easeOut\").id(\"g\") }")
        let rg = try XCTUnwrap(made.first)
        rv.runtime.set("w", .int(200)); rv.updateNow()
        XCTAssertEqual(rg.sizes.last, CGSize(width: 200, height: 40))
        XCTAssertEqual(try XCTUnwrap(rg.transitions.last ?? nil).duration, 0.3, accuracy: 0.0001)

        made = []
        let sh = try makeView("state w = 200\nVStack { Path(\"M0 0 L10 0 L10 10 L0 10 Z\").frame(width: w, height: 40).glass(radius: 10).animation(duration: 0.1, curve: \"easeOut\").id(\"p\") }")
        let sg = try XCTUnwrap(made.first)
        sh.runtime.set("w", .int(120)); sh.updateNow()
        XCTAssertEqual(sg.sizes.last, CGSize(width: 200, height: 40))
        sh.runtime.set("w", .int(260)); sh.updateNow()
        XCTAssertEqual(sg.sizes.last, CGSize(width: 260, height: 40))
        sh.runtime.set("w", .int(150)); sh.updateNow()
        let deadline = Date().addingTimeInterval(10)
        while sg.sizes.last != CGSize(width: 150, height: 40), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertEqual(sg.sizes.last, CGSize(width: 150, height: 40))
        XCTAssertTrue(sg.transitions.allSatisfy { $0 == nil })

        let wasLazy = Renderer.lazyHostedGlass
        Renderer.lazyHostedGlass = true
        defer { Renderer.lazyHostedGlass = wasLazy }
        let lv = try makeView("ScrollView { List { for i in range(100) key i { ZStack {}.frame(width: 100, height: 30).glass(radius: 12).id(\"glass\\(i)\") } } }.frame(width: 200, height: 150).id(\"scroll\")")
        let sc = try XCTUnwrap(lv.element(id: "scroll"))
        func hosted(_ i: Int) -> Bool { (lv.element(id: "glass\(i)")?.renderObject as? LoomLayer)?.surface?.hostedGlass != nil }
        XCTAssertTrue(hosted(0) && hosted(8))
        lv.scroll(sc, toOffset: 2400, animated: false)
        XCTAssertTrue(hosted(80) && !hosted(0) && (0..<100).filter(hosted).count < 20)
        Renderer.lazyHostedGlass = wasLazy

        made = []
        let rec = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") } else { ZStack {}.frame(width: 80, height: 40).glass(radius: 10).id(\"h\") } }")
        let a = try slot(rec, "g")
        rec.runtime.set("on", .bool(false)); rec.updateNow()
        XCTAssertTrue(a === (try slot(rec, "h")) && made.count == 1)

        made = []
        let opt = try makeView("state visible = true\nstate width = 80\nVStack { if visible { ZStack {}.frame(width: width, height: 40).glass(radius: 10).id(\"default\"); ZStack {}.frame(width: width, height: 40).backdrop([\"material\": \"glass\", \"radius\": 10, \"reuse\": false]).animation(duration: 0.3, curve: \"easeOut\").id(\"fresh\") } }")
        let ord = try slot(opt, "default"), fr = try slot(opt, "fresh"), c0 = made.count
        opt.runtime.set("width", .int(120)); opt.updateNow()
        XCTAssertTrue(try slot(opt, "fresh") === fr && made.count == c0)
        opt.runtime.set("visible", .bool(false)); opt.updateNow()
        opt.runtime.set("visible", .bool(true)); opt.updateNow()
        XCTAssertTrue(try slot(opt, "default") === ord && (try slot(opt, "fresh")) !== fr && made.count == c0 + 1)

        made = []
        let tintPool = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#0000ff\").id(\"b\"); ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#ff0000\").id(\"r\") } else { ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#0000ff\").id(\"b2\") } }")
        let blue = try slot(tintPool, "b")
        tintPool.runtime.set("on", .bool(false)); tintPool.updateNow()
        XCTAssertTrue(try slot(tintPool, "b2") === blue && made.count == 2)

        made = []
        let tv = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let tg = try XCTUnwrap(made.first), b0 = tg.specs.count
        tv.updateNow(); XCTAssertEqual(tg.specs.count, b0)
        tv.theme = .dark; tv.updateNow(); XCTAssertTrue(tg.specs.count == b0 + 1 && made.count == 1)

        weak var weakView: LoomView?, weakHost: NSView?, weakGlass: NSView?
        try autoreleasepool {
            made = []
            let v = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") } ZStack {}.frame(width: 60, height: 40).glass(radius: 999, appearance: \"dark\") }")
            weakHost = try XCTUnwrap(made.first?.view.superview)
            v.runtime.set("on", .bool(false)); v.updateNow()
            weakView = v; weakGlass = made.first?.view
            windows.forEach { $0.contentView = nil; $0.close() }; windows = []; made = []
        }
        CATransaction.flush()
        XCTAssertNil(weakView); XCTAssertNil(weakHost); XCTAssertNil(weakGlass)
    }

    func testInteractivePressStretchComposeAndNonInteractive() throws {
        let view = try makeView("VStack(spacing: 0) { ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true).pressScale(1.03).onTap { }.id(\"g\") }")
        let e = try XCTUnwrap(element(view, id: "g")), layer = try XCTUnwrap(e.renderObject as? LoomLayer)
        let c = CGPoint(x: e.frame.midX, y: e.frame.midY)
        view.mouseDown(with: event(view, .leftMouseDown, c))
        XCTAssertEqual(try XCTUnwrap(layer.pressTransform).m11, 1.1, accuracy: 0.0001)
        XCTAssertNotNil(layer.animation(forKey: LoomGlassTouch.key))
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: c.x + 30, y: c.y + 8)))
        let right = try XCTUnwrap(layer.pressTransform)
        XCTAssertTrue(right.m11 > right.m22 && right.m41 > 0 && right.m42 > 0)
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: c.x - 4, y: c.y - 30)))
        let up = try XCTUnwrap(layer.pressTransform)
        XCTAssertTrue(up.m22 > up.m11 && up.m41 < 0 && up.m42 < 0)
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: c.x - 4, y: c.y - 30)))
        XCTAssertTrue(layer.pressTransform == nil && CATransform3DIsIdentity(layer.transform))

        let comp = try makeView("state s = 1\nVStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true).scale(s).id(\"g\") }")
        let cl = try XCTUnwrap(element(comp, id: "g")?.renderObject as? LoomLayer)
        LoomGlassTouch.apply(cl, CATransform3DMakeScale(1.1, 1.1, 1), spring: nil)
        comp.runtime.set("s", .double(2)); comp.updateNow()
        XCTAssertEqual(cl.transform.m11, 2.2, accuracy: 0.0001)
        LoomGlassTouch.apply(cl, nil, spring: nil)
        XCTAssertEqual(cl.transform.m11, 2, accuracy: 0.0001)

        let plain = try makeView("VStack(spacing: 0) { ZStack {}.frame(width: 40, height: 40).glass(radius: 999).pressScale(1.03).onTap { }.id(\"g\") }")
        let pe = try XCTUnwrap(element(plain, id: "g")), pl = try XCTUnwrap(pe.renderObject as? LoomLayer)
        plain.mouseDown(with: event(plain, .leftMouseDown, CGPoint(x: pe.frame.midX, y: pe.frame.midY)))
        XCTAssertNil(pl.pressTransform)
        plain.mouseUp(with: event(plain, .leftMouseUp, CGPoint(x: pe.frame.midX, y: pe.frame.midY)))
    }
}
