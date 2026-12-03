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

        init() {
            view.wantsLayer = true
        }

        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
            specs.append(spec)
            sizes.append(size)
            transitions.append(transition)
            view.frame = CGRect(origin: .zero, size: size)
        }
    }

    private var windows: [NSWindow] = []
    private var made: [FakeGlass] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        made = []
        super.tearDown()
    }

    private func makeView(_ source: String, factory: Bool = true) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        if factory {
            context.makeGlass = { [unowned self] _ in
                let g = FakeGlass()
                self.made.append(g)
                return g
            }
        }
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, id: String) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testHostedGlassSitsUnderTheChildrenInsideTheElement() throws {
        let view = try makeView("VStack { ZStack { Text(\"Hi\") }.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
        let slot = try XCTUnwrap(layer.surface?.hostedGlass)
        XCTAssertNil(layer.surface?.glass)
        XCTAssertEqual(made.count, 1)
        XCTAssertTrue(slot.host.superview === view)
        XCTAssertTrue(made[0].view.superview === slot.host)
        XCTAssertTrue(layer.sublayers?.first === slot.layer)
        XCTAssertEqual(layer.sublayers?.count ?? 0, 2)
        XCTAssertEqual(slot.host.frame, CGRect(x: 0, y: 0, width: 120, height: 40))
        XCTAssertEqual(made[0].sizes.last, CGSize(width: 120, height: 40))
    }

    func testClipOptionClipsOnlyTheHostedGlassToItsRadius() throws {
        let view = try makeView("VStack { ZStack { Text(\"Hi\") }.frame(width: 154, height: 40).glass(radius: 20, clip: true).id(\"c\") ImageButton(image: \"x\", width: 40, height: 40).glass(radius: 999).id(\"b\") }")
        let clipped = try XCTUnwrap(element(view, id: "c")?.renderObject as? LoomLayer)
        let host = try XCTUnwrap(clipped.surface?.hostedGlass?.layer)
        XCTAssertTrue(host.masksToBounds)
        XCTAssertEqual(host.cornerRadius, 20)
        if #available(macOS 10.15, *) { XCTAssertEqual(host.cornerCurve, .continuous) }
        XCTAssertFalse(clipped.masksToBounds)
        let button = try XCTUnwrap(element(view, id: "b")?.renderObject as? LoomLayer)
        let buttonHost = try XCTUnwrap(button.surface?.hostedGlass?.layer)
        XCTAssertFalse(buttonHost.masksToBounds)
        XCTAssertEqual(buttonHost.cornerRadius, 0)
    }

    func testAppKitDoesNotTakeThePinnedLayerBack() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
        let slot = try XCTUnwrap(layer.surface?.hostedGlass)
        let other = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        other.wantsLayer = true
        view.addSubview(other)
        let pinned = try XCTUnwrap(slot.layer)
        view.layer?.sublayers = (view.layer?.sublayers ?? []) + [pinned]
        view.layer?.addSublayer(pinned)
        view.layer?.insertSublayer(pinned, at: 0)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        XCTAssertTrue(slot.layer?.superlayer === layer)
        XCTAssertTrue(layer.sublayers?.first === slot.layer)
        XCTAssertTrue(other.superview === view)
    }

    func testHitTestingSkipsTheHostedGlass() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let hit = view.hitTest(NSPoint(x: 10, y: 10))
        XCTAssertTrue(hit === view)
    }

    func testSpecFollowsTintAlphaAndAppearance() throws {
        let view = try makeView("state t = 0\nVStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 15, tint: t == 0 ? nil : \"#ff0000\", tintAlpha: t == 0 ? 0.4 : 0.5, appearance: t == 0 ? nil : \"dark\", shadow: false).id(\"g\") }")
        let first = try XCTUnwrap(made.last?.specs.last)
        XCTAssertEqual(first.radius, 15)
        XCTAssertNil(first.tint)
        XCTAssertEqual(first.tintAlpha, 0.4, accuracy: 0.0001)
        XCTAssertNil(first.appearance)
        XCTAssertFalse(first.shadow)
        XCTAssertTrue(first.border)
        view.runtime.set("t", .int(1))
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        let second = try XCTUnwrap(made.last?.specs.last)
        XCTAssertEqual(second.appearance, "dark")
        let tint = try XCTUnwrap(second.tint?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components)
        XCTAssertEqual(tint[0], 1, accuracy: 0.001)
        XCTAssertEqual(tint[3], 0.5, accuracy: 0.001)
    }

    func testFloatTintKeepsItsComponents() throws {
        let view = try makeView("state t = [0.2607, 0.5593, 1.0]\nVStack { ZStack {}.frame(width: 54, height: 54).glass(radius: 27, tint: t, tintAlpha: 0.84).id(\"g\") }")
        let first = try XCTUnwrap(made.last?.specs.last?.tint)
        XCTAssertEqual(first.colorSpace?.name, CGColorSpace.sRGB)
        let c = try XCTUnwrap(first.components)
        XCTAssertEqual(c[0], 0.2607, accuracy: 0.000001)
        XCTAssertEqual(c[1], 0.5593, accuracy: 0.000001)
        XCTAssertEqual(c[2], 1, accuracy: 0.000001)
        XCTAssertEqual(c[3], 0.84, accuracy: 0.000001)
        view.runtime.set("t", .list([.double(0.1), .double(0.2), .double(0.3), .double(0.5)]))
        view.updateNow()
        let second = try XCTUnwrap(made.last?.specs.last?.tint?.components)
        XCTAssertEqual(second[0], 0.1, accuracy: 0.000001)
        XCTAssertEqual(second[2], 0.3, accuracy: 0.000001)
        XCTAssertEqual(second[3], 0.84, accuracy: 0.000001)
    }

    func testFloatTintWithoutAFactory() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 54, height: 54).glass(radius: 27, tint: [0.25, 0.5, 0.75, 1], tintAlpha: 0.5).id(\"g\") }", factory: false)
        let tint = Renderer.glassTint(.list([.double(0.25), .double(0.5), .double(0.75)]), theme: .light)
        XCTAssertEqual(tint.components ?? [], [0.25, 0.5, 0.75, 1])
        XCTAssertNotNil(element(view, id: "g")?.renderObject as? LoomLayer)
        XCTAssertTrue(Renderer.glassTint(.string("#ff0000"), theme: .light).components?.first == 1)
    }

    func testResizeAnimatesWithTheElementCurve() throws {
        let view = try makeView("state w = 120\nVStack { ZStack {}.frame(width: w, height: 40).glass(radius: 999).animation(duration: 0.3, curve: \"easeOut\").id(\"g\") }")
        let glass = try XCTUnwrap(made.first)
        view.runtime.set("w", .int(200))
        view.updateNow()
        XCTAssertEqual(glass.sizes.last, CGSize(width: 200, height: 40))
        let transition = try XCTUnwrap(glass.transitions.last ?? nil)
        XCTAssertEqual(transition.duration, 0.3, accuracy: 0.0001)
    }

    func testLazyRowsAttachHostedGlassOnlyNearTheViewport() throws {
        let wasLazy = Renderer.lazyHostedGlass
        Renderer.lazyHostedGlass = true
        defer { Renderer.lazyHostedGlass = wasLazy }
        let view = try makeView("""
        ScrollView {
            List {
                for i in range(100) key i {
                    ZStack {}.frame(width: 100, height: 30).glass(radius: 12).id("glass\\(i)")
                }
            }
        }.frame(width: 200, height: 150).id("scroll")
        """)
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        func hosted(_ i: Int) -> Bool { (view.element(id: "glass\(i)")?.renderObject as? LoomLayer)?.surface?.hostedGlass != nil }
        func rendered(_ i: Int) -> Bool { view.element(id: "glass\(i)")?.renderObject != nil }
        XCTAssertTrue(hosted(0))
        XCTAssertTrue(hosted(8))
        view.scroll(scroll, toOffset: 600, animated: false)
        XCTAssertTrue(hosted(20))
        let parked = try XCTUnwrap((0..<100).last { $0 < 20 && rendered($0) && !hosted($0) })
        view.scroll(scroll, toOffset: CGFloat(parked * 30 - 60), animated: false)
        XCTAssertTrue(hosted(parked))
        view.scroll(scroll, toOffset: 2400, animated: false)
        XCTAssertTrue(hosted(80))
        XCTAssertFalse(hosted(0))
        XCTAssertLessThan((0..<100).filter(hosted).count, 20)
    }

    func testRemovedGlassIsRecycledAndReused() throws {
        let view = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") } else { ZStack {}.frame(width: 80, height: 40).glass(radius: 10).id(\"h\") } }")
        let a = try XCTUnwrap((element(view, id: "g")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
        XCTAssertEqual(made.count, 1)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let root = try XCTUnwrap(view.layer as? LoomRootLayer)
        let h = try XCTUnwrap(element(view, id: "h")?.renderObject as? LoomLayer)
        let b = try XCTUnwrap(h.surface?.hostedGlass)
        XCTAssertTrue(a === b)
        XCTAssertTrue(b.layer?.superlayer === h)
        XCTAssertTrue(b.host.superview === view)
        XCTAssertEqual(made.first?.sizes.last, CGSize(width: 80, height: 40))
        XCTAssertEqual(made.first?.specs.last?.radius, 10)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(root.pinned.count, 1)
    }

    func testHostedGlassCanOptOutOfPoolingWithoutRebuildingOnResize() throws {
        let view = try makeView("""
        state visible = true
        state width = 80
        VStack {
            if visible {
                ZStack {}.frame(width: width, height: 40).glass(radius: 10).id("default")
                ZStack {}.frame(width: width, height: 40)
                    .backdrop(["material": "glass", "radius": 10, "reuse": false])
                    .animation(duration: 0.3, curve: "easeOut").id("fresh")
            }
        }
        """)
        func slot(_ id: String) throws -> LoomHostedGlassSlot {
            try XCTUnwrap((element(view, id: id)?.renderObject as? LoomLayer)?.surface?.hostedGlass)
        }
        let ordinary = try slot("default")
        let fresh = try slot("fresh")
        let countAtMount = made.count
        let mounted = try XCTUnwrap(fresh.glass as? FakeGlass)

        view.runtime.set("width", .int(120))
        view.updateNow()
        XCTAssertTrue(try slot("fresh") === fresh)
        XCTAssertEqual(made.count, countAtMount)
        XCTAssertEqual(mounted.sizes.last, CGSize(width: 120, height: 40))
        XCTAssertEqual(try XCTUnwrap(mounted.transitions.last ?? nil).duration, 0.3, accuracy: 0.0001)

        view.runtime.set("visible", .bool(false))
        view.updateNow()
        XCTAssertNil(fresh.layer?.superlayer)
        XCTAssertNil(fresh.host.superview)

        view.runtime.set("visible", .bool(true))
        view.updateNow()
        XCTAssertTrue(try slot("default") === ordinary)
        XCTAssertFalse(try slot("fresh") === fresh)
        XCTAssertEqual(made.count, countAtMount + 1)
    }

    func testPooledGlassIsReusedForTheSameTint() throws {
        let view = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#0000ff\").id(\"b\"); ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#ff0000\").id(\"r\") } else { ZStack {}.frame(width: 80, height: 40).glass(radius: 10, tint: \"#0000ff\").id(\"b2\") } }")
        let blue = try XCTUnwrap((element(view, id: "b")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
        XCTAssertEqual(made.count, 2)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let reused = try XCTUnwrap((element(view, id: "b2")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
        XCTAssertTrue(reused === blue)
        XCTAssertEqual(made.count, 2)
    }

    func testThemeChangeUpdatesTheHostedGlass() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }")
        let glass = try XCTUnwrap(made.first)
        let before = glass.specs.count
        view.updateNow()
        XCTAssertEqual(glass.specs.count, before)
        view.theme = .dark
        view.updateNow()
        XCTAssertEqual(glass.specs.count, before + 1)
        XCTAssertEqual(made.count, 1)
    }

    func testChromeAppearanceFollowsTheBackgroundLightness() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 36, height: 36).glass(radius: 999, appearance: \"chrome\").id(\"g\") }")
        XCTAssertEqual(made.last?.specs.last?.appearance, "light")
        view.theme = .dark
        view.updateNow()
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made.last?.specs.last?.appearance, "dark")
    }

    func testWithoutAFactoryGlassIsCloned() throws {
        let view = try makeView("VStack { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") }", factory: false)
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
        XCTAssertNil(layer.surface?.hostedGlass)
        XCTAssertNotNil(layer.surface?.glass)
    }

    func testHostedGlassAndLoomViewAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakHost: NSView?
        weak var weakGlass: NSView?
        try autoreleasepool {
            let view = try makeView("state on = true\nVStack { if on { ZStack {}.frame(width: 120, height: 40).glass(radius: 999).id(\"g\") } ZStack {}.frame(width: 60, height: 40).glass(radius: 999, appearance: \"dark\") }")
            let slot = try XCTUnwrap((element(view, id: "g")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            view.runtime.set("on", .bool(false))
            view.updateNow()
            XCTAssertNil(slot.host.superview)
            XCTAssertNil(slot.layer?.superlayer)
            XCTAssertEqual((view.layer as? LoomRootLayer)?.pinned.count, 1)
            weakView = view
            weakHost = slot.host
            weakGlass = made.first?.view
            windows.forEach { $0.contentView = nil; $0.close() }
            windows = []
            made = []
        }
        CATransaction.flush()
        XCTAssertNil(weakView)
        XCTAssertNil(weakHost)
        XCTAssertNil(weakGlass)
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testInteractiveGlassLiftsStretchesAndSettlesWithTheHostedGlass() throws {
        let view = try makeView("VStack(spacing: 0) { ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true).pressScale(1.03).onTap { }.id(\"g\") }")
        let e = try XCTUnwrap(element(view, id: "g"))
        let layer = try XCTUnwrap(e.renderObject as? LoomLayer)
        let slot = try XCTUnwrap(layer.surface?.hostedGlass)
        let c = CGPoint(x: e.frame.midX, y: e.frame.midY)
        view.mouseDown(with: event(view, .leftMouseDown, c))
        let pressed = try XCTUnwrap(layer.pressTransform)
        XCTAssertEqual(pressed.m11, 1.1, accuracy: 0.0001)
        XCTAssertEqual(pressed.m22, 1.1, accuracy: 0.0001)
        XCTAssertNotNil(layer.animation(forKey: LoomGlassTouch.key))
        XCTAssertNil(layer.animation(forKey: LoomView.pressScaleKey))
        XCTAssertEqual(layer.opacity, 1)
        XCTAssertTrue(slot.layer?.superlayer === layer)
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: c.x + 30, y: c.y + 8)))
        let right = try XCTUnwrap(layer.pressTransform)
        XCTAssertGreaterThan(right.m11, right.m22)
        XCTAssertGreaterThan(right.m41, 0)
        XCTAssertGreaterThan(right.m42, 0)
        view.mouseDragged(with: event(view, .leftMouseDragged, CGPoint(x: c.x - 4, y: c.y - 30)))
        let up = try XCTUnwrap(layer.pressTransform)
        XCTAssertGreaterThan(up.m22, up.m11)
        XCTAssertLessThan(up.m41, 0)
        XCTAssertLessThan(up.m42, 0)
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: c.x - 4, y: c.y - 30)))
        XCTAssertNil(layer.pressTransform)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        XCTAssertNotNil(layer.animation(forKey: LoomGlassTouch.key))
    }

    func testPressTransformComposesWithTheStyleTransform() throws {
        let view = try makeView("state s = 1\nVStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 999, interactive: true).scale(s).id(\"g\") }")
        let layer = try XCTUnwrap(element(view, id: "g")?.renderObject as? LoomLayer)
        LoomGlassTouch.apply(layer, CATransform3DMakeScale(1.1, 1.1, 1), spring: nil)
        view.runtime.set("s", .double(2))
        view.updateNow()
        XCTAssertEqual(layer.transform.m11, 2.2, accuracy: 0.0001)
        LoomGlassTouch.apply(layer, nil, spring: nil)
        XCTAssertEqual(layer.transform.m11, 2, accuracy: 0.0001)
    }

    func testNonInteractiveGlassKeepsThePressScale() throws {
        let view = try makeView("VStack(spacing: 0) { ZStack {}.frame(width: 40, height: 40).glass(radius: 999).pressScale(1.03).onTap { }.id(\"g\") }")
        let e = try XCTUnwrap(element(view, id: "g"))
        let layer = try XCTUnwrap(e.renderObject as? LoomLayer)
        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: e.frame.midX, y: e.frame.midY)))
        XCTAssertNil(layer.pressTransform)
        XCTAssertNil(layer.animation(forKey: LoomGlassTouch.key))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: e.frame.midX, y: e.frame.midY)))
    }
}
