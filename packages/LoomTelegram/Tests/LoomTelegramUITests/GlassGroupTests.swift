import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class GlassGroupTests: XCTestCase {
    final class FakeGlass: LoomHostedGlass {
        let view = NSView()
        var updatedSizes: [CGSize] = []
        init() { view.wantsLayer = true }
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) { updatedSizes.append(size) }
    }

    final class FakeGroup: LoomHostedGlassGroup {
        let view = NSView()
        let spacing: CGFloat
        var members: [ObjectIdentifier: CGRect] = [:]
        var removed = 0
        var size: CGSize = .zero
        var layouts = 0
        var orderChanges = 0
        var rejectsOrder = false
        var placements: [(frame: CGRect, transition: LoomGlassTransition?)] = []
        var presses: [(glass: ObjectIdentifier, transform: CATransform3D, spring: LoomSpring?)] = []
        var calls: [String] = []
        init(spacing: CGFloat) { self.spacing = spacing; view.wantsLayer = true }
        func add(_ glass: LoomHostedGlass) { members[ObjectIdentifier(glass)] = .null; view.addSubview(glass.view) }
        func remove(_ glass: LoomHostedGlass) { calls.append("remove"); members[ObjectIdentifier(glass)] = nil; removed += 1; glass.view.removeFromSuperview() }
        func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
            XCTAssertEqual(Set(glasses.map(ObjectIdentifier.init)), Set(members.keys))
            guard !rejectsOrder else { return false }
            orderChanges += 1
            view.subviews = glasses.map(\.view)
            return true
        }
        func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
            members[ObjectIdentifier(glass)] = frame
            glass.view.frame = frame
            placements.append((frame, transition))
            return [glass.view.layer].compactMap { $0 }
        }
        func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {
            calls.append("press")
            presses.append((ObjectIdentifier(glass), transform, spring))
        }
        func layout(size: CGSize) { self.size = size; layouts += 1 }
    }

    private final class PlacementClock {
        var now: CFTimeInterval = 100
        var deadline: CFTimeInterval?
        var work: DispatchWorkItem?
        init(_ renderer: Renderer) {
            renderer.glassPlacementClock = { [self] in now }
            renderer.scheduleGlassPlacement = { [self] delay, item in deadline = now + delay; work = item }
        }
        func advance(by interval: CFTimeInterval) {
            now += interval
            guard let deadline, now >= deadline, let work else { return }
            self.deadline = nil; self.work = nil; work.perform()
        }
    }

    private var windows: [NSWindow] = []
    private var groups: [FakeGroup] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        groups = []
        super.tearDown()
    }

    private func makeView(_ source: String, grouping: Bool = true) throws -> LoomView {
        try makeView(LoomCompiler.compile(source, prelude: LoomPrelude.telegram), grouping: grouping)
    }

    private func makeView(_ doc: Document, grouping: Bool = true) throws -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.makeGlass = { _ in FakeGlass() }
        if grouping { context.makeGlassGroup = { [unowned self] spacing in let g = FakeGroup(spacing: spacing); self.groups.append(g); return g } }
        let frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        let view = LoomView(document: try Document(data: doc.encoded()), context: context, frame: frame, rendersInitially: false)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.adoptBacking(of: window)
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(try XCTUnwrap(view.element(id: id), id).renderObject as? LoomLayer, id)
    }

    private func glass(_ view: LoomView, _ id: String) throws -> LoomHostedGlassSlot {
        try XCTUnwrap(layer(view, id).surface?.hostedGlass, id)
    }

    private func groupSlot(_ view: LoomView, _ id: String = "group") throws -> LoomHostedGlassGroupSlot {
        try XCTUnwrap(layer(view, id).surface?.glassGroup, id)
    }

    private func assertOrder(_ ids: [String], in view: LoomView, group id: String = "group") throws {
        let tier = try XCTUnwrap(groupSlot(view, id).tiers.first)
        let expected = try ids.map { ObjectIdentifier(try glass(view, $0).glass.view) }
        XCTAssertEqual(tier.members.map { ObjectIdentifier($0.glass.view) }, expected)
        XCTAssertEqual(tier.group.view.subviews.map(ObjectIdentifier.init), expected)
    }

    private func event(_ view: LoomView, _ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func center(_ view: LoomView, _ id: String) throws -> CGPoint {
        let r = view.rect(of: try XCTUnwrap(view.element(id: id)))
        return CGPoint(x: r.midX, y: r.midY)
    }

    private let row = """
    state pills = false
    VStack {
        HStack(spacing: 10) {
            ZStack { Text("a") }.frame(width: 80, height: 60).glass(radius: 16).id("a")
            ZStack { Text("b") }.frame(width: 80, height: 60).glass(radius: 16).id("b")
            ZStack {
                Rect().frame(width: 80, height: 60).glass(radius: 16).id("c")
                if pills { ZStack {}.frame(width: 40, height: 20).glass(radius: 999).id("pill") }
            }.frame(width: 80, height: 60)
        }.padding(leading: 12).glassGroup().id("row")
    }
    """

    func testGroupingTiersStandaloneRemovalAndCompileSpacing() throws {
        let view = try makeView(row)
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertTrue((group.spacing, group.members.count) == (0, 3))
        let rowLayer = try layer(view, "row")
        let slot = try XCTUnwrap(rowLayer.surface?.glassGroup)
        XCTAssertTrue(rowLayer.sublayers?.first === slot.tiers.first?.host.layer)
        XCTAssertTrue(slot.tiers.first?.host.superview === view)
        XCTAssertEqual(group.size, rowLayer.bounds.size)
        let a = try layer(view, "a"), b = try layer(view, "b")
        let frames = group.members.values.sorted { $0.minX < $1.minX }
        XCTAssertEqual(frames[0], a.convert(a.bounds, to: rowLayer))
        XCTAssertEqual(frames[1], b.convert(b.bounds, to: rowLayer))
        XCTAssertTrue((frames[0].minX, frames[1].minX) == (12, 102))

        view.runtime.set("pills", .bool(true)); view.updateNow()
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(slot.tiers.count, 2)
        XCTAssertTrue(try layer(view, "pill").surface?.hostedGlass?.group === slot.tiers[1])

        let covered = try makeView("""
        VStack { ZStack { Rect().frame(width: 200, height: 60).background("accent"); ZStack {}.frame(width: 80, height: 40).glass(radius: 16).id("covered"); ZStack {}.frame(width: 80, height: 40).glass(radius: 16).offsetY(100).id("free") }.frame(width: 200, height: 200).glassGroup().id("group") }
        """)
        XCTAssertNil(try glass(covered, "covered").group)
        XCTAssertNotNil(try glass(covered, "free").group)

        let blendingCovered = try makeView("""
        VStack { ZStack { Rect().frame(width: 200, height: 60).background("accent"); ZStack {}.frame(width: 80, height: 40).glass(radius: 16).id("covered") }.frame(width: 200, height: 200).glassGroup(spacing: 5).id("group") }
        """)
        XCTAssertTrue(try glass(blendingCovered, "covered").group === groupSlot(blendingCovered).tiers.first)

        groups.removeAll()
        let overlap = try makeView("""
        state pills = true
        VStack {
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("a")
                ZStack {}.frame(width: 200, height: 40).glass(radius: 20).offsetX(44).id("t")
                ZStack {}.frame(width: 40, height: 40).glass(radius: 20).offsetX(200).id("v")
                if pills { ZStack {}.frame(width: 200, height: 40).glass(radius: 20).offsetX(44).id("same") }
            }.frame(width: 300, height: 60).glassGroup(spacing: 5).id("group")
        }
        """)
        let og = try XCTUnwrap(groups.first)
        XCTAssertTrue((groups.count, og.spacing, og.members.count) == (1, 5, 4))
        for id in ["a", "t", "v", "same"] { XCTAssertTrue(try glass(overlap, id).group === groupSlot(overlap).tiers[0]) }
        overlap.runtime.set("pills", .bool(false)); overlap.updateNow()
        XCTAssertEqual(og.members.count, 3)

        groups.removeAll()
        let removable = try makeView("state on = true\n" + row.replacingOccurrences(of: ".glassGroup()", with: ".glassGroup(spacing: on ? 0 : nil)"))
        let rg = try XCTUnwrap(groups.first)
        removable.runtime.set("on", .bool(false)); removable.updateNow()
        XCTAssertTrue((rg.members.count, rg.removed) == (0, 3))
        let ra = try layer(removable, "a")
        XCTAssertNil(ra.surface?.hostedGlass?.group)
        XCTAssertTrue(ra.sublayers?.first === ra.surface?.hostedGlass?.layer)

        let noFactory = try makeView(row, grouping: false)
        XCTAssertNil(try layer(noFactory, "row").surface?.glassGroup)
        XCTAssertTrue(try layer(noFactory, "a").sublayers?.first === glass(noFactory, "a").layer)

        for (src, sp) in [("VStack { VStack { Text(\"x\") }.glassGroup().id(\"v\") }", 0.0), ("VStack { VStack { Text(\"x\") }.glassGroup(spacing: 6).id(\"v\") }", 6.0), ("VStack { VStack { Text(\"x\") }.glassGroup(3).id(\"v\") }", 3.0)] {
            let v = try makeView(src)
            XCTAssertEqual(v.element(id: "v")?.style.glassGroup, CGFloat(sp))
        }
    }

    func testDeclaredBlockersKindsClippingAndNesting() throws {
        let matrix: Value = .list([.int(2), .int(0), .int(0), .int(1), .int(0), .int(0)])
        let tracks: Value = .list([.int(0), .int(1)])
        let colors: Value = .list([.string("#ff0000"), .string("#00ff00")])
        let props: [(PropKey, Value)] = [
            (.clip, .bool(true)), (.corners, .record(["topLeading": .int(7), "curve": .string("drawn")])),
            (.mask, .string("group")), (.maskContent, .bool(true)), (.shader, .record(["name": .string("identity")])),
            (.opacity, .double(0.5)), (.keyframes, .record(["opacity": tracks])),
            (.scale, .double(0.9)), (.scaleX, .double(0.9)), (.scaleY, .double(0.9)),
            (.rotation, .int(10)), (.rotation3D, .record(["angle": .int(10)])),
            (.transform, .record(["matrix": matrix])), (.anchor, .string("leading")),
            (.cube, .record(["progress": .double(0.5)])), (.keyframes, .record(["rotation": tracks])),
            (.keyframes, .record(["x": tracks])), (.keyframes, .record(["y": tracks])),
            (.background, .string("clear")), (.background, .string("#0000ff00")),
            (.keyframes, .record(["background": colors])),
            (.gradient, .record(["colors": .list([.string("red"), .string("blue")])])),
            (.gradient, .record(["type": .string("shimmer"), "colors": .list([.string("red"), .string("blue")])])),
            (.gradient, .record(["type": .string("wallpaper"), "colors": .list([.string("red"), .string("blue")])])),
            (.blur, .int(3)), (.keyframes, .record(["blur": tracks])), (.blend, .string("multiply")),
            (.borderWidth, .int(1)), (.borderSides, .record(["leading": .int(1)])),
            (.dash, .list([.int(2), .int(1)])), (.stroke, .record(["end": .double(0.5)])),
            (.shadow, .int(2)), (.shadowStyle, .record(["radius": .int(2)])),
            (.keyframes, .record(["shadowOpacity": tracks])),
            (.hoverColor, .string("accent")), (.pressColor, .string("accent")),
            (.rasterize, .bool(true)), (.particles, .record(["birthRate": .int(1)])),
            (.replicate, .record(["count": .int(1)])), (.pathData, .string("M0 0 L10 10")),
            (.aboveNatives, .bool(true)), (.physics, .record(["gravity": .int(0)])),
            (.body, .record(["type": .string("static")])), (.pager, .bool(true)),
        ]
        let base = try LoomCompiler.compile("""
        ZStack { ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member") }.id("wrapper"); ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("control") }.frame(width: 160, height: 120).glassGroup(spacing: 5).id("group")
        """, prelude: LoomPrelude.telegram)
        try assertOrder(["member", "control"], in: makeView(base))
        let ancestorOnly: [(PropKey, Value)] = [(.backdrop, .record(["material": .string("window")])), (.backdrop, .record(["blur": .int(3)]))]
        for id in ["member", "wrapper"] {
            let idx = try XCTUnwrap(base.nodes.firstIndex { $0.prop(.id) == .constant(.string(id)) })
            for (key, value) in props + (id == "wrapper" ? ancestorOnly : []) {
                var doc = base; doc.nodes[idx].props.append(Prop(key, .constant(value)))
                let v = try makeView(doc)
                XCTAssertNil(try glass(v, "member").group, "\(id): \(key)")
                try assertOrder(["control"], in: v)
                windows.removeLast().close(); groups.removeAll()
            }
        }
        let wrapIdx = try XCTUnwrap(base.nodes.firstIndex { $0.prop(.id) == .constant(.string("wrapper")) })
        for kind: NodeKind in [.rect, .circle, .divider, .image, .svg, .scroll, .hscroll, .list, .hlist] {
            var doc = base; doc.nodes[wrapIdx].kind = kind
            let v = try makeView(doc)
            XCTAssertNil(try glass(v, "member").group, "\(kind)")
            try assertOrder(["control"], in: v)
            windows.removeLast().close(); groups.removeAll()
        }

        let clipView = try makeView("""
        ZStack {
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("child") }.frame(width: 40, height: 40).glass(radius: 16, clip: true).id("clipped")
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("inside") }.frame(width: 40, height: 40).glass(radius: 16, interactive: true).id("interactive")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("plain")
        }.glassGroup(spacing: 5).id("group")
        """)
        for id in ["child", "clipped", "inside"] { XCTAssertNil(try glass(clipView, id).group, id) }
        try assertOrder(["interactive", "plain"], in: clipView)

        let nested = try makeView("""
        state faded = false
        ZStack {
            ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("send") }.frame(width: 100, height: 40).glass(radius: 16).opacity(faded ? 0.5 : 1).offsetX(0.25).id("field")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("voice")
        }.glassGroup(spacing: 5).id("group")
        """)
        try assertOrder(["field", "send", "voice"], in: nested)
        nested.runtime.set("faded", .bool(true)); nested.updateNow()
        XCTAssertNil(try glass(nested, "field").group)
        XCTAssertNil(try glass(nested, "send").group)
        nested.runtime.set("faded", .bool(false)); nested.updateNow()
        try assertOrder(["field", "send", "voice"], in: nested)

        let innerGroup = try makeView("""
        state nested = false
        ZStack {
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("innerMember") }.glassGroup(spacing: nested ? 5 : nil).id("inner")
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("outerMember")
        }.glassGroup(spacing: 5).id("group")
        """)
        try assertOrder(["innerMember", "outerMember"], in: innerGroup)
        innerGroup.runtime.set("nested", .bool(true)); innerGroup.updateNow()
        try assertOrder(["outerMember"], in: innerGroup)
        try assertOrder(["innerMember"], in: innerGroup, group: "inner")
        innerGroup.runtime.set("nested", .bool(false)); innerGroup.updateNow()
        try assertOrder(["innerMember", "outerMember"], in: innerGroup)
    }

    func testMembershipWalksComposerReorderTierOrderAndLifecycle() throws {
        let v1 = try makeView("""
        state wide = false
        state extra = false
        ZStack {
            ZStack {}.frame(width: wide ? 90 : 80, height: 40).glass(radius: 16, appearance: "chrome").pressScale(1.1).pressOpacity(0.7).animation(0.4).onTap { }.id("field")
            if extra { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("extra") }
        }.glassGroup(spacing: 5).id("group")
        """)
        let g1 = try groupSlot(v1), field = try layer(v1, "field"), walks1 = g1.membershipWalks, tier1 = try XCTUnwrap(glass(v1, "field").group)
        LoomView.pressScale(field, 1.1, true)
        v1.renderer.pressGlassGroups(field, scale: 1.1, on: true)
        XCTAssertEqual(try XCTUnwrap(glass(v1, "field").pressTransform).m11, 1.1, accuracy: 0.0001)
        v1.runtime.set("wide", .bool(true)); v1.updateNow()
        v1.theme = .dark
        XCTAssertTrue(try glass(v1, "field").group === tier1)
        XCTAssertEqual(g1.membershipWalks, walks1)
        v1.runtime.set("extra", .bool(true)); v1.updateNow()
        try assertOrder(["field", "extra"], in: v1)
        XCTAssertEqual(g1.membershipWalks, walks1 + 1)

        let hidden = try makeView("""
        state tick = 0
        state recording = false
        ZStack {
            Text("\\(tick)").hidden(!recording).id("timer")
            ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("nested") }.opacity(1 - tick * 0.01).hidden(!recording)
            ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("member")
        }.glassGroup(spacing: 5).id("group")
        """)
        let hg = try groupSlot(hidden), hWalks = hg.membershipWalks
        for tick in 1...5 { hidden.runtime.set("tick", .int(tick)); hidden.updateNow(); XCTAssertEqual(hg.membershipWalks, hWalks) }
        hidden.runtime.set("recording", .bool(true)); hidden.runtime.set("tick", .int(0)); hidden.updateNow()
        try assertOrder(["nested", "member"], in: hidden)

        let comp = try makeView("""
        ZStack { ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("blending") }.glassGroup(spacing: 5).id("group"); ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("pooled") }.glassGroup() }
        """)
        comp.renderer.composer = LoomTransformComposer(host: comp, transformers: [], hitters: [])
        comp.renderer.render(comp.runtime.root, removed: [], animation: 0)
        XCTAssertNil(try glass(comp, "blending").group)
        XCTAssertNotNil(try glass(comp, "pooled").group)
        comp.renderer.composer = nil
        comp.renderer.render(comp.runtime.root, removed: [], animation: 0)
        try assertOrder(["blending"], in: comp)

        groups.removeAll()
        let toggle = try makeView("""
        state middle = true
        on toggleMiddle() { withAnimation(0.4) { middle = !middle } }
        ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("a"); if middle { ZStack { Text("b") }.frame(width: 40, height: 40).glass(radius: 16).transition("grow|shrink/0.4").id("b") }; ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id("c") }.glassGroup(spacing: 5).id("group")
        """)
        let oldB = try glass(toggle, "b")
        XCTAssertTrue(toggle.runtime.handle("toggleMiddle")); toggle.updateNow()
        XCTAssertNil(oldB.group)
        try assertOrder(["a", "c"], in: toggle)
        XCTAssertTrue(toggle.runtime.handle("toggleMiddle")); toggle.updateNow()
        try assertOrder(["a", "b", "c"], in: toggle)

        groups.removeAll()
        let reorder = try makeView("state items = [\"a\", \"b\", \"c\"]\nZStack { for item in items key item { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(item) } }.glassGroup(spacing: 5).id(\"group\")")
        let rg = try XCTUnwrap(groups.first), rSlot = try groupSlot(reorder), rA = try glass(reorder, "a")
        rg.rejectsOrder = true
        reorder.runtime.set("items", .list([.string("c"), .string("a"), .string("b")])); reorder.updateNow()
        XCTAssertTrue(rSlot.membershipDirty)
        rg.rejectsOrder = false
        reorder.renderer.placeGlassGroups(blendingOnly: true)
        XCTAssertTrue(try glass(reorder, "a") === rA)
        try assertOrder(["c", "a", "b"], in: reorder)

        let paint = try makeView("""
        state painted = true
        ZStack { ZStack {}.frame(width: 60, height: 40).glass(radius: 16).id("child") }.frame(width: 120, height: 80).glass(radius: 20, appearance: "chrome").background(painted ? "accent" : "clear").cornerRadius(topLeading: 7, bottomTrailing: 10).gradient(colors: painted ? [] : ["accent", "red"]).glassGroup(spacing: 5).id("group")
        """)
        let pGroup = try groupSlot(paint), pLayer = try XCTUnwrap(pGroup.layer), pTier = try XCTUnwrap(pGroup.tiers.first?.host.layer)
        for painted in [true, false, true] {
            paint.runtime.set("painted", .bool(painted)); paint.updateNow()
            let layers = try XCTUnwrap(pLayer.sublayers)
            let ti = try XCTUnwrap(layers.firstIndex { $0 === pTier })
            XCTAssertTrue(layers[..<ti].contains { $0 === (try? glass(paint, "group").layer) })
            XCTAssertTrue(layers[..<ti].contains { painted ? ($0 is LoomBoxFillLayer) : ($0 is LoomGradientLayer) })
            XCTAssertTrue(layers.dropFirst(ti + 1).first === (try layer(paint, "child")))
        }

        let sw = try makeView("state blend = false\nZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(\"a\"); ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(\"b\") }.glassGroup(spacing: blend ? 5 : 0).id(\"group\")")
        XCTAssertEqual(try groupSlot(sw).tiers.count, 2)
        sw.runtime.set("blend", .bool(true)); sw.updateNow()
        try assertOrder(["a", "b"], in: sw)
        let memberA = try glass(sw, "a"), wrapper = try XCTUnwrap(memberA.glass.view.layer), sibling = CALayer()
        memberA.placedLayers = [sibling]
        for l in [wrapper, sibling] {
            let b = CABasicAnimation(keyPath: "bounds"); b.duration = 1; l.add(b, forKey: "bounds")
            let o = CABasicAnimation(keyPath: "opacity"); o.duration = 1; l.add(o, forKey: "opacity")
        }
        sw.runtime.set("blend", .bool(false)); sw.updateNow()
        XCTAssertEqual(try groupSlot(sw).tiers.count, 2)
        for l in [wrapper, sibling] { XCTAssertNil(l.animation(forKey: "bounds")); XCTAssertNotNil(l.animation(forKey: "opacity")) }

        let pagerView = try makeView("state page = 0\nPager(selection: $page) { ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(\"member\") }.glassGroup(spacing: 5).id(\"group\"); ZStack { Text(\"Other\") } }.fillWidth().fillHeight().id(\"pager\")")
        let pSlot = try groupSlot(pagerView)
        pagerView.runtime.set("page", .int(1)); pagerView.updateNow()
        pagerView.pagerSettled(try XCTUnwrap(pagerView.element(id: "pager")))
        XCTAssertTrue(pSlot.tiers.isEmpty)
        pagerView.runtime.set("page", .int(0)); pagerView.updateNow()
        try assertOrder(["member"], in: pagerView)

        let lazyRow = try makeView("ScrollView { List { for i in range(100) key i { ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(\"glass\\(i)\") }.frame(width: 100, height: 60).glassGroup(spacing: 5).id(\"row\\(i)\") } } }.frame(width: 200, height: 150).id(\"scroll\")")
        let r0Slot = try groupSlot(lazyRow, "row0"), sc = try XCTUnwrap(lazyRow.element(id: "scroll"))
        lazyRow.scroll(sc, toOffset: 3000, animated: false)
        XCTAssertTrue(r0Slot.tiers.isEmpty)
        lazyRow.scroll(sc, toOffset: 0, animated: false)
        try assertOrder(["glass0"], in: lazyRow, group: "row0")
    }

    func testLazyGlassGridAndBakedGlass() throws {
        let wasLazy = Renderer.lazyHostedGlass
        defer { Renderer.lazyHostedGlass = wasLazy }
        Renderer.lazyHostedGlass = true
        let listView = try makeView("ScrollView { List { for i in range(80) key i { HStack(spacing: 10) { for j in range(3) key j { ZStack { Text(\"g\\(i)-\\(j)\").id(\"t\\(i)-\\(j)\") }.frame(width: 100, height: 90).glass(radius: 16).id(\"c\\(i)-\\(j)\") } }.frame(height: 100).glassGroup().id(\"row\\(i)\") } } }.frame(width: 400, height: 300).id(\"scroll\")")
        let lScroll = try XCTUnwrap(listView.element(id: "scroll"))
        for off: CGFloat in [0, 740, 2220, 1200, 4000, 0] {
            listView.scroll(lScroll, toOffset: off, animated: false)
            for i in 0..<80 where CGFloat(i) * 100 + 100 > off && CGFloat(i) * 100 < off + 300 {
                for j in 0..<3 {
                    let l = try layer(listView, "c\(i)-\(j)")
                    XCTAssertNotNil(l.surface?.hostedGlass)
                    XCTAssertNotNil(listView.element(id: "t\(i)-\(j)")?.renderObject)
                }
            }
        }

        let gridSrc = """
        state items = []
        ScrollView {
            List(spacing: 0) {
                Rect().frame(height: 200).fillWidth()
                LazyGrid(columns: 3, spacing: 10, rowSpacing: 10) {
                    for g in items key g.id {
                        ZStack(alignment: .topLeading) {
                            Rect().frame(width: 100, height: 150).glass(radius: 16).id("g\\(g.id)")
                            VStack(spacing: 0) { Text("t\\(g.id)").id("t\\(g.id)") }.frame(width: 100, height: 150)
                            VStack(spacing: 0) { ZStack { Text("p\\(g.id)") }.frame(width: 60, height: 24).glass(radius: 999, tintAlpha: 0.2).id("p\\(g.id)") }.justify(.end).padding(bottom: 10).frame(width: 100, height: 150)
                        }.frame(width: 100, height: 150).transition("bounce").id("c\\(g.id)")
                    }
                }.frame(width: 320).margin(leading: 16)
            }
        }.frame(width: 400, height: 300).id("scroll")
        """
        func makeItems(_ n: Int) -> Value { .list((0..<n).map { .record(["id": .int($0)]) }) }
        for (lazy, mode) in [(true, 0), (false, 0), (false, 1), (false, 2)] {
            Renderer.lazyHostedGlass = lazy
            let v = try makeView(gridSrc, grouping: false)
            if mode == 0 { v.runtime.set("items", makeItems(150)); v.updateNow() }
            else if mode == 1 {
                v.runtime.set("items", makeItems(150)); v.updateNow()
                v.viewWillStartLiveResize()
                for h in stride(from: CGFloat(240), through: 300, by: 12) { v.setFrameSize(NSSize(width: 400, height: h)) }
                v.viewDidEndLiveResize()
            } else {
                v.viewWillStartLiveResize(); v.setFrameSize(NSSize(width: 400, height: 240))
                v.runtime.set("items", makeItems(150)); v.updateNow()
                for h in stride(from: CGFloat(252), through: 300, by: 12) { v.setFrameSize(NSSize(width: 400, height: h)) }
                v.viewDidEndLiveResize()
            }
            let sc = try XCTUnwrap(v.element(id: "scroll"))
            for step in [CGFloat(0), 600, 2400, 1200, 4800, 0] {
                v.scroll(sc, by: step - sc.scrollOffset.y); v.updateNow()
                let top = sc.scrollOffset.y
                for i in 0..<150 where 200 + CGFloat(i / 3) * 160 + 150 > top && 200 + CGFloat(i / 3) * 160 < top + 300 {
                    let l = try layer(v, "c\(i)")
                    XCTAssertNil(l.animation(forKey: "appear"))
                    let gl = try layer(v, "g\(i)")
                    XCTAssertTrue(l.surface?.hostedGlass != nil || gl.surface?.hostedGlass != nil)
                    XCTAssertNotNil(v.element(id: "t\(i)")?.renderObject)
                }
            }
            v.runtime.set("items", makeItems(210)); v.updateNow()
            v.scroll(sc, by: sc.contentSize.height - 300 - sc.scrollOffset.y); v.updateNow()
            XCTAssertNotNil(v.element(id: "t209")?.renderObject)
        }
        Renderer.lazyHostedGlass = wasLazy

        let bakedView = try makeView("""
        state on = true
        HStack(spacing: 10) {
            Rect().frame(width: 100, height: 150).glass(radius: 16, look: on ? "baked" : "live").id("a")
            Rect().frame(width: 80, height: 120).glass(radius: 16, look: "baked").id("c")
            ZStack { Text("1") }.frame(width: 60, height: 24).glass(radius: 999, tint: [1, 0.9, 0.7], look: "baked").id("pill")
        }.glassGroup()
        """)
        let ba = try XCTUnwrap(layer(bakedView, "a").surface?.baked), bc = try XCTUnwrap(layer(bakedView, "c").surface?.baked), bp = try XCTUnwrap(layer(bakedView, "pill").surface?.baked)
        XCTAssertTrue(ba.contents as CFTypeRef? === bc.contents as CFTypeRef?)
        XCTAssertFalse(ba.contents as CFTypeRef? === bp.contents as CFTypeRef?)
        XCTAssertFalse(bakedView.subviews.contains { $0 is LoomGlassHostView })
        bakedView.runtime.set("on", .bool(false)); bakedView.updateNow()
        XCTAssertNil(try layer(bakedView, "a").surface?.baked)
        XCTAssertNotNil(try layer(bakedView, "a").surface?.hostedGlass)
    }

    private func interactiveGlass(spacing: Int = 5, modifiers: String = "") throws -> LoomView {
        try makeView("""
        state width = 40
        state faded = false
        state dark = false
        ZStack { ZStack {}.frame(width: width, height: 40).glass(radius: 16, appearance: dark ? "dark" : "light", interactive: true).onTap { }\(modifiers).id("member") }.frame(width: 200, height: 100).glassGroup(spacing: \(spacing)).id("group")
        """)
    }

    func testInteractivePressScaleAndHoldLifecycle() throws {
        let view = try interactiveGlass()
        let g = try groupSlot(view), m = try glass(view, "member"), l = try layer(view, "member")
        let host = try XCTUnwrap(m.group?.group as? FakeGroup), frame = m.placed, pt = try center(view, "member")
        let walks = g.membershipWalks, pCount = host.placements.count
        view.mouseDown(with: event(view, .leftMouseDown, pt))
        XCTAssertEqual(host.presses.last?.spring, .liftOn)
        XCTAssertTrue(CATransform3DEqualToTransform(try XCTUnwrap(host.presses.last?.transform), try XCTUnwrap(l.pressTransform)))
        view.updateNow()
        XCTAssertTrue((g.membershipWalks, host.placements.count, m.placed) == (walks, pCount, frame))
        let drag = CGPoint(x: pt.x + 8, y: pt.y + 5)
        view.mouseDragged(with: event(view, .leftMouseDragged, drag))
        XCTAssertNil(host.presses.last?.spring)
        view.mouseUp(with: event(view, .leftMouseUp, drag))
        XCTAssertEqual(host.presses.last?.spring, .liftOff)
        XCTAssertNil(m.pressTransform)

        let trans = try interactiveGlass(modifiers: ".offsetX(6)")
        let tm = try glass(trans, "member"), th = try XCTUnwrap(tm.group?.group as? FakeGroup), tpt = try center(trans, "member")
        trans.mouseDown(with: event(trans, .leftMouseDown, tpt)); trans.updateNow()
        let tp = try XCTUnwrap(try layer(trans, "member").pressTransform)
        XCTAssertEqual(try XCTUnwrap(th.presses.last).transform.m41, tp.m41 + (tp.m11 - 1) * 6, accuracy: 0.000001)
        trans.mouseUp(with: event(trans, .leftMouseUp, tpt))

        let leave = try interactiveGlass(modifiers: ".opacity(faded ? 0.5 : 1)")
        let lm = try glass(leave, "member"), lh = try XCTUnwrap(lm.group?.group as? FakeGroup), lpt = try center(leave, "member")
        leave.mouseDown(with: event(leave, .leftMouseDown, lpt))
        leave.runtime.set("faded", .bool(true)); leave.updateNow()
        XCTAssertEqual(Array(lh.calls.suffix(2)), ["press", "remove"])
        XCTAssertNil(lm.pressTransform)
        leave.mouseUp(with: event(leave, .leftMouseUp, lpt))

        let replace = try interactiveGlass()
        let oldM = try glass(replace, "member"), rh = try XCTUnwrap(oldM.group?.group as? FakeGroup), rpt = try center(replace, "member")
        replace.mouseDown(with: event(replace, .leftMouseDown, rpt))
        let held = try XCTUnwrap(oldM.pressTransform)
        replace.runtime.set("dark", .bool(true)); replace.updateNow()
        let newM = try glass(replace, "member")
        XCTAssertFalse(oldM === newM)
        XCTAssertTrue(CATransform3DEqualToTransform(try XCTUnwrap(rh.presses.last).transform, held))
        replace.mouseUp(with: event(replace, .leftMouseUp, rpt))

        let ps = try makeView("""
        ZStack { ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).id("centered"); ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(28).offsetY(12).id("offset") }.frame(width: 120, height: 80).pressScale(1.1).onTap { }.id("card") }.frame(width: 200, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let cG = try glass(ps, "centered"), oG = try glass(ps, "offset"), ph = try XCTUnwrap(cG.group?.group as? FakeGroup), ppt = try center(ps, "card")
        ps.mouseDown(with: event(ps, .leftMouseDown, ppt))
        XCTAssertEqual(ph.presses.count, 2)
        let second = try XCTUnwrap(ph.presses.first { $0.glass == ObjectIdentifier(oG.glass) })
        XCTAssertEqual(second.transform.m41, 0.1 * (oG.placed.midX - cG.placed.midX), accuracy: 0.000001)
        ps.mouseUp(with: event(ps, .leftMouseUp, ppt))
        XCTAssertEqual(ph.presses.count, 4)

        let nb = try makeView("ZStack { ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(28).id(\"offset\") }.frame(width: 120, height: 80).pressScale(1.1).onTap { }.id(\"card\") }.frame(width: 200, height: 100).glassGroup(spacing: 0).id(\"group\")")
        let nbCard = try layer(nb, "card"), nbMem = try glass(nb, "offset"), nbOrig = nbMem.placed
        nb.renderer.pressGlassGroups(nbCard, scale: 1.1, on: true)
        XCTAssertEqual(nbMem.placed.width, nbOrig.width * 1.1, accuracy: 0.0001)
        nb.renderer.pressGlassGroups(nbCard, scale: 1.1, on: false)
        XCTAssertEqual(nbMem.placed, nbOrig)

        let zView = try interactiveGlass(spacing: 0)
        XCTAssertNil(try glass(zView, "member").group)

        let dis = try makeView("state interactive = true\nZStack { ZStack { ZStack {}.frame(width: 20, height: 20).glass(radius: 10).offsetX(15).id(\"child\") }.frame(width: 60, height: 40).glass(radius: 16, interactive: interactive).onTap { }.id(\"parent\") }.frame(width: 200, height: 100).glassGroup(spacing: 5).id(\"group\")")
        let dChild = try glass(dis, "child"), dUnpressed = dis.renderer.snap(try layer(dis, "child").convert(try layer(dis, "child").bounds, to: try layer(dis, "group")))
        let dpt = try center(dis, "parent")
        dis.mouseDown(with: event(dis, .leftMouseDown, dpt))
        dis.runtime.set("interactive", .bool(false)); dis.updateNow()
        try assertOrder(["parent", "child"], in: dis)
        XCTAssertEqual(dChild.placed, dUnpressed)
        dis.mouseUp(with: event(dis, .leftMouseUp, dpt))
    }

    private func resizingGlass(spacing: Int = 5, animation: String = ".animation(duration: 0.6, curve: \"easeOut\")") throws -> LoomView {
        try makeView("state width = 40\nZStack(alignment: .topLeading) { ZStack {}.frame(width: width, height: 40).glass(radius: 16)\(animation).id(\"member\") }.frame(width: 200, height: 80).glassGroup(spacing: \(spacing)).id(\"group\")")
    }

    private func widthResizingGroup() throws -> LoomView {
        try makeView("""
        state width = 200
        state height = 80
        state x = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).margin(leading: x).animation(duration: 0, curve: "easeOut").id("left")
                ZStack {}.frame(width: 40, height: 40).glass(radius: 16).margin(leading: width - 52).animation(duration: 0, curve: "easeOut").id("right")
            }.frame(width: width, height: height).glassGroup(spacing: 5).id("group")
        }
        """)
    }

    func testMemberAndGroupResizeContainerPolicy() throws {
        let v = try resizingGlass(animation: ".animation(duration: width == 80 ? 0.6 : 0.3, curve: width == 80 ? \"linear\" : \"easeOut\")")
        let g = try XCTUnwrap(groups.first), m = try glass(v, "member"), fake = try XCTUnwrap(m.glass as? FakeGlass)
        fake.updatedSizes.removeAll()
        v.runtime.set("width", .int(80)); v.updateNow()
        XCTAssertEqual(try XCTUnwrap(g.placements.last?.transition).duration, 0.6, accuracy: 0.001)
        v.runtime.set("width", .double(101.3)); v.updateNow()
        XCTAssertEqual(try XCTUnwrap(g.placements.last?.transition).duration, 0.3, accuracy: 0.001)
        XCTAssertTrue(fake.updatedSizes.isEmpty)
        XCTAssertEqual(m.placed.width * v.renderer.scale, (m.placed.width * v.renderer.scale).rounded())

        groups.removeAll()
        let wr = try widthResizingGroup()
        let wg = try XCTUnwrap(groups.first), tier = try XCTUnwrap(groupSlot(wr).tiers.first), layouts = wg.layouts, pCount = wg.placements.count
        let clock = PlacementClock(wr.renderer)
        wr.runtime.set("width", .int(160)); wr.updateNow()
        XCTAssertTrue((wg.placements.count, wg.layouts, wg.size) == (pCount + 1, layouts, CGSize(width: 200, height: 80)))
        XCTAssertEqual(tier.pendingSize, CGSize(width: 160, height: 80))
        XCTAssertNil(clock.work)
        wr.runtime.set("width", .int(200)); wr.updateNow()
        XCTAssertNil(tier.pendingSize)
        wr.runtime.set("width", .int(240)); wr.updateNow()
        XCTAssertTrue((wg.layouts, wg.size) == (layouts + 1, CGSize(width: 240, height: 80)))
        wr.runtime.set("width", .int(100)); wr.updateNow()
        wr.runtime.set("x", .int(70)); wr.updateNow()
        XCTAssertEqual(try glass(wr, "left").placed, CGRect(x: 70, y: 0, width: 40, height: 40))
        XCTAssertNil(tier.pendingSize)

        groups.removeAll()
        let pv = try makeView("""
        state panelWidth = 190
        ZStack(alignment: .topLeading) { ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("bar"); ZStack { Text("Add Contact").lineLimit(1).id("title") }.frame(width: panelWidth, height: 36).glass(radius: 20).margin(top: 50).id("panel") }.frame(width: 200, height: 90).glassGroup(spacing: 5).id("group")
        """)
        let title = try XCTUnwrap(pv.element(id: "title")), box = try XCTUnwrap(title.textLayout), shapes = pv.metrics.textLayouts
        pv.runtime.set("panelWidth", .int(150)); pv.updateNow()
        XCTAssertTrue(title.textLayout === box)
        XCTAssertEqual(pv.metrics.textLayouts, shapes)
    }

    func testFreshJoinDelayedPlacementSpeedsCurvesAndRetirement() throws {
        let join = try makeView("state shown = false\nZStack(alignment: .topLeading) { ZStack(alignment: .topLeading) { if shown { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).id(\"member\") } }.frame(width: 90, height: 60).animation(duration: 1, curve: \"linear\").id(\"parent\") }.frame(width: 200, height: 100).glassGroup(spacing: 5).id(\"group\")")
        let jClock = PlacementClock(join.renderer), parent = try layer(join, "parent")
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: CGPoint(x: parent.position.x + 30, y: parent.position.y))
        move.duration = 2; move.beginTime = parent.convertTime(jClock.now, from: nil) + 0.5; move.fillMode = .backwards; move.isRemovedOnCompletion = false
        parent.add(move, forKey: "position")
        join.runtime.set("shown", .bool(true)); join.updateNow()
        let jHost = try XCTUnwrap(groups.last), jMem = try glass(join, "member")
        XCTAssertEqual(try XCTUnwrap(jHost.placements.first).frame.minX - jMem.placed.minX, 30, accuracy: 1)
        jClock.advance(by: 1)
        XCTAssertEqual(try XCTUnwrap(jHost.placements.last?.transition?.duration), 1.5, accuracy: 0.0001)

        final class DisplayedLayer: CALayer {
            var displayed: DisplayedLayer?
            override func presentation() -> Self? { displayed as? Self }
        }
        let dGroup = CALayer(), dParent = DisplayedLayer(), dMember = CALayer(), disp = DisplayedLayer()
        dParent.frame = CGRect(x: 10, y: 15, width: 90, height: 60); dMember.frame = CGRect(x: 5, y: 5, width: 40, height: 40)
        dGroup.addSublayer(dParent); dParent.addSublayer(dMember)
        disp.position = CGPoint(x: dParent.position.x + 30, y: dParent.position.y); disp.transform = CATransform3DMakeTranslation(70, 0, 0)
        dParent.displayed = disp
        let now: CFTimeInterval = 100
        let mAnim = CABasicAnimation(keyPath: "position"); mAnim.beginTime = dParent.convertTime(now, from: nil) - 0.5; mAnim.duration = 2; dParent.add(mAnim, forKey: "position")
        let tAnim = CABasicAnimation(keyPath: "transform"); tAnim.beginTime = mAnim.beginTime; tAnim.duration = 5; dParent.add(tAnim, forKey: "transform")
        let motion = try XCTUnwrap(Renderer(theme: .light, root: dGroup).blendingGlassMotion(from: dMember, to: dGroup, joining: true, now: now))
        XCTAssertEqual(motion.initialFrame, CGRect(x: 45, y: 20, width: 40, height: 40))

        groups.removeAll()
        let matched = try makeView("state moved = false\nZStack(alignment: .topLeading) { if moved { ZStack {}.frame(width: 80, height: 40).margin(leading: 70).glass(radius: 16).matchedGeometry(\"field\").animation(duration: 0.5, curve: \"easeOut\").id(\"new\") } else { ZStack {}.frame(width: 40, height: 40).glass(radius: 16).matchedGeometry(\"field\").id(\"old\") } }.frame(width: 200, height: 80).glassGroup(spacing: 5).id(\"group\")")
        let mg = try XCTUnwrap(groups.first), prevFrame = try glass(matched, "old").placed
        mg.placements.removeAll()
        matched.runtime.set("moved", .bool(true)); matched.updateNow()
        XCTAssertEqual(mg.placements.first?.frame, prevFrame)
        XCTAssertEqual(try XCTUnwrap(mg.placements.last?.transition).duration, 0.5, accuracy: 0.001)

        groups.removeAll()
        let del = try makeView("state width = 40\nstate shown = true\nZStack(alignment: .topLeading) { if shown { ZStack {}.frame(width: width, height: 40).glass(radius: 16, tint: \"accent\").animation(duration: 0.5, curve: \"easeOut\", delay: 0.1).id(\"member\") } }.frame(width: 200, height: 80).glassGroup(spacing: 5).id(\"group\")")
        let dg = try XCTUnwrap(groups.first), dm = try glass(del, "member"), dClock = PlacementClock(del.renderer)
        del.runtime.set("width", .int(80)); del.updateNow()
        XCTAssertEqual(dg.placements.last?.frame.width, 40)
        del.theme = .dark
        XCTAssertEqual(dg.placements.last?.frame.width, 40)
        dClock.advance(by: 0.25)
        XCTAssertEqual(dg.placements.last?.frame.width, 80)
        XCTAssertEqual(try XCTUnwrap(dg.placements.last?.transition).duration, 0.35, accuracy: 0.0001)
        del.runtime.set("width", .int(100)); del.updateNow()
        let work = try XCTUnwrap(dm.pendingPlacement?.work)
        del.runtime.set("shown", .bool(false)); del.updateNow()
        XCTAssertTrue(work.isCancelled)

        for (ls, aspd): (Float, Float) in [(0, 1), (0.5, 1), (1, 0), (1, 0.5)] {
            let sv = try resizingGlass(animation: "")
            let sc = PlacementClock(sv.renderer), sl = try layer(sv, "member"), sg = try XCTUnwrap(groups.last)
            sl.speed = ls; sv.renderer.glassMotionPassStart = sc.now
            let a = CABasicAnimation(keyPath: "bounds"); a.fromValue = NSValue(rect: sl.bounds); a.duration = 1; a.speed = aspd
            LoomGlassPlacementMotion.recordInstallation(of: a, at: sc.now); sl.add(a, forKey: "testBounds")
            CATransaction.begin(); CATransaction.setDisableActions(true); sl.bounds.size.width = 100; CATransaction.commit()
            sv.renderer.placeGlassGroups(blendingOnly: true); sv.renderer.glassMotionPassStart = nil
            XCTAssertNil(sg.placements.last?.transition)
            XCTAssertEqual(sg.placements.last?.frame.width, 100)
        }

        groups.removeAll()
        let springV = try resizingGlass(animation: ".animation(spring: 0.4, bounce: 0.2)")
        springV.runtime.set("width", .int(80)); springV.updateNow()
        let st = try XCTUnwrap(groups.first?.placements.last?.transition)
        XCTAssertEqual(st.duration, 0.4, accuracy: 0.001)
        var p1: [Float] = [0, 0]; st.timingFunction.getControlPoint(at: 1, values: &p1)
        XCTAssertEqual(p1, [0.5, 1.133])

        groups.removeAll()
        let hdr = try makeView("""
        state panels = true
        ZStack(alignment: .topLeading) {
            ZStack {}.frame(width: 40, height: 40).glass(radius: 20, fadesOut: true).margin(leading: 12, top: 12).id("back")
            if panels { ZStack {}.frame(width: 300, height: 36).glass(radius: 20, fadesOut: true).margin(leading: 12, top: 62).transition("|fade/0.2").id("panels") }
        }.frame(width: 400, height: 100).glassGroup(spacing: 5).id("group")
        """)
        let backM = try glass(hdr, "back"), panelsM = try glass(hdr, "panels"), hTier = try XCTUnwrap(panelsM.group), hHost = try XCTUnwrap(hTier.group as? FakeGroup)
        XCTAssertTrue(hdr.pressGlass(id: "back", transform: CATransform3DMakeScale(1.1, 1.1, 1), spring: LoomSpring(mass: 1.36, stiffness: 568, damping: 39.7)))
        XCTAssertEqual(hHost.presses.last?.glass, ObjectIdentifier(backM.glass))
        XCTAssertFalse(hdr.pressGlass(id: "missing", transform: CATransform3DIdentity, spring: nil))
        hdr.runtime.set("panels", .bool(false)); hdr.updateNow()
        XCTAssertTrue(hTier.retiring.contains { $0 === panelsM })
        XCTAssertEqual(hHost.removed, 0)
        hdr.renderer.finishGlassRetirement(panelsM, in: hTier)
        XCTAssertTrue(hTier.retiring.isEmpty)
        XCTAssertEqual(hHost.removed, 1)

        let noFade = try makeView("state shown = true\nZStack(alignment: .topLeading) { if shown { ZStack {}.frame(width: 300, height: 36).glass(radius: 20).transition(\"|fade/0.2\").id(\"panels\") } }.frame(width: 400, height: 100).glassGroup(spacing: 5).id(\"group\")")
        let nfm = try glass(noFade, "panels"), nft = try XCTUnwrap(nfm.group)
        noFade.runtime.set("shown", .bool(false)); noFade.updateNow()
        XCTAssertTrue(nft.retiring.isEmpty)
        XCTAssertNil(nfm.group)
    }
}
