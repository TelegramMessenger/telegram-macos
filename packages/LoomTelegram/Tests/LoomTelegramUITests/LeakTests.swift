import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

private final class LeakInlineMedia: LoomInlineMedia {
    let layer = CALayer()
    func setPlayable(_ playable: Bool) {}
}

private final class LeakInlineSource: LoomImageSource {
    weak var media: LeakInlineMedia?
    func handles(_ name: String) -> Bool { false }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? { nil }
    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        let m = LeakInlineMedia()
        media = m
        return m
    }
}

private final class WeakBox {
    weak var value: AnyObject?
    let label: String
    init(_ value: AnyObject?, _ label: String) { self.value = value; self.label = label }
}

private final class FakeLeakGlass: LoomHostedGlass {
    let view = NSView()
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) { view.frame = CGRect(origin: .zero, size: size) }
}

private final class FakeLeakGlassGroup: LoomHostedGlassGroup {
    let view = NSView()
    func add(_ glass: LoomHostedGlass) { view.addSubview(glass.view) }
    func remove(_ glass: LoomHostedGlass) { glass.view.removeFromSuperview() }
    func setOrder(_ glasses: [LoomHostedGlass]) -> Bool { view.subviews = glasses.map(\.view); return true }
    func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
        glass.view.frame = frame
        return [glass.view.layer].compactMap { $0 }
    }
    func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {}
    func layout(size: CGSize) { view.frame = CGRect(origin: .zero, size: size) }
}

final class LeakTests: XCTestCase {
    override func invokeTest() {
        LoomHostProfile.current = .telegram
        super.invokeTest()
    }

    override class func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
    }

    let source = """
    state on = true
    state items = [["id": 1, "t": "a"], ["id": 2, "t": "b"]]
    ScrollView {
        VStack(spacing: 4) {
            Toggle("On", isOn: $on)
            for item in items key item.id { Text(item.t).onTap { emit("tap", item.id) } }
            if on { Text("on").transition(.fade) }
            List { for i in range(200) { Text("row \\(i)") } }.frame(height: 200)
        }
    }
    """

    private func makeWindow(_ size: NSSize, style: NSWindow.StyleMask = [.borderless], defer flag: Bool = false) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: flag)
        w.isReleasedWhenClosed = false
        return w
    }

    private func mouse(_ type: NSEvent.EventType, in view: LoomView, window: NSWindow, at p: CGPoint) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func assertViewFreed(
        _ source: String,
        prelude: String? = LoomPrelude.telegram,
        size: NSSize = NSSize(width: 300, height: 200),
        context: LoomUIContext = LoomUIContext(theme: .light, localize: { $0 }),
        images: LoomImageSource? = nil,
        trust: LoomTrust = .app,
        file: StaticString = #filePath,
        line: UInt = #line,
        exercise: (LoomView, NSWindow) throws -> [WeakBox]
    ) throws {
        var tracked: [WeakBox] = []
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile(source, prelude: prelude, trust: trust).encoded())
            let v = LoomView(document: doc, context: context, frame: NSRect(origin: .zero, size: size), images: images, trust: trust)
            let w = makeWindow(size)
            w.contentView = v
            v.updateNow()
            tracked = [WeakBox(v, "LoomView")] + (try exercise(v, w))
            w.contentView = nil
            w.close()
        }
        drain { tracked.allSatisfy { $0.value == nil } }
        for box in tracked { XCTAssertNil(box.value, "\(box.label) leaked", file: file, line: line) }
    }

    func testCoreWidgetsAndEffectsAreFreedWithTheView() throws {
        try assertViewFreed("""
        state pb = ["duration": 10, "offset": 2, "speed": 1]
        VStack { Slider(0.3, lineWidth: 2).linear(["ranges": [[0, 1]], "align": "center"]).playback(pb).frame(width: 200, height: 2).id("bar") }
        """, size: NSSize(width: 300, height: 50)) { v, _ in
            let l = v.element(id: "bar")?.renderObject as? BarLayer
            XCTAssertNotNil(l?.linear)
            return [WeakBox(l, "linear BarLayer")]
        }

        try assertViewFreed("""
        state time = ["hours": 9, "minutes": 5, "seconds": 30]
        VStack { TimePicker(time: time).frame(width: 120, height: 30).glass(radius: 16).id("t").onChange { time = newValue } }
        """, size: NSSize(width: 300, height: 50)) { v, w in
            XCTAssertTrue(v.focusField(id: "t"))
            let r = w.firstResponder as? LoomKeyFieldResponder
            XCTAssertNotNil(r)
            return [WeakBox(r, "TimePicker responder")]
        }

        try assertViewFreed("""
        state code = "12"
        VStack { CodeField(count: 5, code: $code).id("code").onTap { code = "" } }
        """, size: NSSize(width: 300, height: 50)) { v, w in
            XCTAssertTrue(v.focusField(id: "code"))
            let r = try XCTUnwrap(w.firstResponder as? LoomKeyFieldResponder)
            for (k, ch) in [(UInt16(20), "3"), (51, "\u{7f}")] {
                r.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: k)!)
            }
            return [WeakBox(r, "CodeField responder")]
        }

        try assertViewFreed("""
        state r = [0.1, 0.9]
        state v = ["y0", "y1"]
        state xs = [1704067200, 1704153600, 1704240000, 1704326400]
        state ss = [["id": "y0", "name": "Joined", "color": "#34C759", "values": [10, 25, 18, 40]], ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [3, 6, 4, 8]]]
        VStack(spacing: 8) {
            Chart(type: .line, series: ss, x: xs, range: $r, visible: $v, animated: true).id("c")
            ChartPreview(type: .line, series: ss, x: xs, range: $r, visible: $v).id("p")
            ChartLegend(series: ss, visible: $v).id("l")
        }
        """, prelude: nil, size: NSSize(width: 420, height: 360)) { v, _ in
            let c = try XCTUnwrap(v.element(id: "c")?.renderObject as? ChartLayer)
            let p = try XCTUnwrap(v.element(id: "p")?.renderObject as? ChartPreviewLayer)
            let l = try XCTUnwrap(v.element(id: "l")?.renderObject as? ChartLegendLayer)
            c.hover(at: CGPoint(x: 200, y: 120))
            _ = l.toggle(index: 1)
            c.applyInteractiveRange(0.15...0.75, dragging: true)
            return [WeakBox(c, "ChartLayer"), WeakBox(p, "ChartPreviewLayer"), WeakBox(l, "ChartLegendLayer")]
        }

        try assertViewFreed("""
        state v = 0.5
        ZStack(alignment: .topLeading) { Slider(value: $v, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).id("volume") }.frame(width: 60, height: 140)
        """, size: NSSize(width: 60, height: 140)) { v, w in
            let e = try XCTUnwrap(v.element(id: "volume"))
            let layer = try XCTUnwrap(e.renderObject as? BarLayer)
            let r = v.rect(of: e)
            let knob = CGPoint(x: r.minX + layer.knob.frame.midX, y: r.minY + layer.knob.frame.midY)
            v.mouseDown(with: self.mouse(.leftMouseDown, in: v, window: w, at: knob))
            v.mouseDragged(with: self.mouse(.leftMouseDragged, in: v, window: w, at: CGPoint(x: knob.x, y: knob.y - 12)))
            let wheel = try XCTUnwrap(NSEvent(cgEvent: try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 6, wheel2: 0, wheel3: 0))))
            v.scrollWheel(with: wheel, at: CGPoint(x: r.midX, y: r.midY))
            XCTAssertTrue(v.renderer.hasVerticalSlider)
            return [WeakBox(layer, "vertical BarLayer")]
        }

        try assertViewFreed("""
        state deadline = 0
        VStack { FireTimer(deadline: deadline, timeout: 30, colors: ["green", "red"], disc: 36).id("timer").onChange { emit("timer", newValue) } }
        """, size: NSSize(width: 100, height: 100)) { v, _ in
            v.runtime.set("deadline", .double(Date().timeIntervalSince1970 + 20))
            v.updateNow()
            let layer = try XCTUnwrap(v.element(id: "timer")?.renderObject as? FireTimerLayer)
            XCTAssertTrue(layer.painter.isRunning)
            XCTAssertNotNil(layer.wakeAt)
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            return [WeakBox(layer, "FireTimerLayer"), WeakBox(layer.arcLayer, "arcLayer")]
        }
        XCTAssertTrue(FireTimerPainter.idle)

        try assertViewFreed("""
        state picked = 0
        VStack { Segments(titles: ["A", "B", "C"], selected: picked).frame(width: 300).onChange { picked = newValue }.id("s") }
        """, size: NSSize(width: 400, height: 100)) { v, _ in
            let l = try XCTUnwrap(v.element(id: "s")?.renderObject as? SegmentsLayer)
            l.press(at: CGPoint(x: l.slotFrames[2].midX, y: 20))
            _ = l.release(at: CGPoint(x: l.slotFrames[2].midX, y: 20))
            return [WeakBox(l, "SegmentsLayer"), WeakBox(l.lens.layers, "LoomLensLayers")]
        }

        try assertViewFreed("state revealed = false\nZStack { Rect().frame(width: 200, height: 120) ZStack { Rect().frame(width: 80, height: 30).cornerRadius(15) }.particles(style: \"spoiler\", revealed: revealed).fillWidth().fillHeight().id(\"d\") }", prelude: nil) { v, _ in
            v.runtime.set("revealed", .bool(true))
            v.updateNow()
            let dust = (v.element(id: "d")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomMediaDustLayer }
            XCTAssertNotNil(dust)
            return [WeakBox(dust, "LoomMediaDustLayer")]
        }

        try assertViewFreed("VStack { Rect().cornerRadius(4).gradient(type: \"shimmer\", colors: [\"#74839133\", \"#748391@0.35\", \"clear\"], outside: \"#00000099\").frame(width: 200, height: 24).id(\"s\") Rect().cornerRadius(4).gradient(type: \"shimmer\", colors: [\"clear\", \"#ffffff@0.3\"], static: true).frame(width: 100, height: 40).id(\"g\") }", prelude: nil, size: NSSize(width: 300, height: 100)) { v, _ in
            let s = (v.element(id: "s")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomShimmerBandLayer }
            let g = (v.element(id: "g")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomShimmerBandLayer }
            XCTAssertNotNil(s)
            XCTAssertNotNil(g)
            return [WeakBox(s, "shimmer"), WeakBox(g, "glare")]
        }

        try assertViewFreed("VStack { Text(\"+12.5 GRAM\").roll(pending: true, at: 0).id(\"t\") }", prelude: nil, size: NSSize(width: 200, height: 60)) { v, _ in
            let roll = try XCTUnwrap((v.element(id: "t")?.renderObject as? TextLayer)?.roll)
            return [WeakBox(roll, "TextRoll")]
        }

        try assertViewFreed("VStack { ZStack {}.frame(width: 80, height: 40).backdrop(material: \"window\", tint: \"#00000040\").cornerRadius(10).id(\"m\") }", prelude: nil, size: NSSize(width: 200, height: 100)) { v, _ in
            let mat = try XCTUnwrap((v.element(id: "m")?.renderObject as? LoomLayer)?.surface?.material)
            XCTAssertNotNil(mat.backdrop)
            return [WeakBox(mat, "LoomMaterial"), WeakBox(mat.backdrop, "backdrop")]
        }

        try assertViewFreed("VStack(spacing: 0) { Rect().frame(width: 40, height: 40).fill(.red).id(\"thumb\") }", prelude: nil) { v, _ in
            let proxy = v.interactionView(id: "thumb")
            _ = proxy?.copy()
            v.setInteractionHidden(true, id: "thumb")
            return [WeakBox(proxy, "interactionProxy")]
        }
    }

    func testGlassGroupVariantsAndHostedGlassAreFreedWithView() throws {
        let cases: [(Bool, Bool, Bool)] = [
            (false, false, false), (true, false, false), (false, true, false),
            (false, false, true), (false, true, true), (true, true, false),
        ]
        for (retire, pendingPlacement, pressed) in cases {
            var scheduled: DispatchWorkItem?
            var ctx = LoomUIContext(theme: .light, localize: { $0 })
            ctx.makeGlass = { _ in FakeLeakGlass() }
            ctx.makeGlassGroup = { _ in FakeLeakGlassGroup() }
            try assertViewFreed("""
            state on = true
            state width = 40
            VStack {
                if on {
                    HStack(spacing: 2) {
                        ZStack {}.frame(width: width, height: 40).glass(radius: 20).animation(duration: 0.5, curve: "easeOut", delay: 0.1).id("m")
                        ZStack {}.frame(width: 80, height: 40).glass(radius: 20, interactive: true).onTap { }.id("i")
                    }.glassGroup(spacing: 5).transition("|shrink/0.2").id("blend")
                    HStack(spacing: 10) {
                        ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("pooled") }.pressScale(1.1).id("card")
                    }.glassGroup().id("tiers")
                }
            }
            """, size: NSSize(width: 300, height: 120), context: ctx) { v, w in
                let blend = try XCTUnwrap((v.element(id: "blend")?.renderObject as? LoomLayer)?.surface?.glassGroup)
                let tiers = try XCTUnwrap((v.element(id: "tiers")?.renderObject as? LoomLayer)?.surface?.glassGroup)
                let member = try XCTUnwrap((v.element(id: "m")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
                let tier = try XCTUnwrap(blend.tiers.first)
                XCTAssertEqual(tier.members.count, 2)
                var refs = [
                    WeakBox(tier.group.view, "blend"), WeakBox(tiers.tiers.first?.group.view, "tiers"),
                    WeakBox(member.glass.view, "member"), WeakBox(v.element(id: "m"), "memberElement"),
                    WeakBox(v.element(id: "m")?.renderObject as? LoomLayer, "memberLayer"),
                    WeakBox(blend, "blendSlot"), WeakBox(member, "memberSlot"), WeakBox(tier, "tier"),
                ]
                if pendingPlacement {
                    v.renderer.glassPlacementClock = { 100 }
                    v.renderer.scheduleGlassPlacement = { _, work in scheduled = work }
                    v.runtime.set("width", .int(60))
                    v.updateNow()
                    XCTAssertFalse(try XCTUnwrap(scheduled).isCancelled)
                }
                if pressed {
                    let interactive = try XCTUnwrap(v.element(id: "i"))
                    let slot = try XCTUnwrap((interactive.renderObject as? LoomLayer)?.surface?.hostedGlass)
                    let rect = v.rect(of: interactive)
                    v.mouseDown(with: self.mouse(.leftMouseDown, in: v, window: w, at: CGPoint(x: rect.midX, y: rect.midY)))
                    XCTAssertNotNil(slot.pressTransform)
                    refs += [WeakBox(slot.glass.view, "interactiveGlass"), WeakBox(slot, "interactiveSlot")]
                    let card = try XCTUnwrap(v.element(id: "card")?.renderObject as? LoomLayer)
                    LoomView.pressScale(card, 1.1, true)
                    v.renderer.pressGlassGroups(card, scale: 1.1, on: true)
                }
                if retire {
                    v.runtime.set("on", .bool(false))
                    v.updateNow()
                    XCTAssertTrue(blend.tiers.isEmpty)
                    XCTAssertNil(member.group)
                }
                return refs
            }
            withExtendedLifetime(scheduled) {}
        }

        var ctx = LoomUIContext(theme: .light, localize: { $0 })
        ctx.makeGlass = { _ in FakeLeakGlass() }
        try assertViewFreed("""
        state on = true
        VStack { if on { ZStack {}.frame(width: 80, height: 40).glass(radius: 999, appearance: "dark").id("p") } ZStack { Text("Hi") }.frame(width: 120, height: 40).glass(radius: 999, interactive: true).onTap { }.id("g") }
        """, size: NSSize(width: 300, height: 120), context: ctx) { v, w in
            let slot = try XCTUnwrap((v.element(id: "g")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            let pooled = try XCTUnwrap((v.element(id: "p")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            v.runtime.set("on", .bool(false))
            v.updateNow()
            let e = try XCTUnwrap(v.element(id: "g"))
            v.mouseDown(with: self.mouse(.leftMouseDown, in: v, window: w, at: CGPoint(x: e.frame.midX, y: e.frame.midY)))
            return [WeakBox(slot.host, "host"), WeakBox(pooled.host, "pooled"), WeakBox(slot.glass.view, "glass")]
        }
    }

    func testCounterWithLeavingDigitsIsFreedBeforeItsSweep() throws {
        let originalSchedule = CounterSweeper.shared.schedule
        var scheduledSweeps: [() -> Void] = []
        CounterSweeper.shared.schedule = { _, block in scheduledSweeps.append(block) }
        defer {
            CounterSweeper.shared.schedule = originalSchedule
            for block in scheduledSweeps { block() }
        }
        try assertViewFreed("state n = 18\nVStack { Text(\"\\(n)\").counter().id(\"c\") }", prelude: nil, size: NSSize(width: 200, height: 60)) { v, _ in
            let l = try XCTUnwrap(v.element(id: "c")?.renderObject as? CounterLayer)
            let eight = l.clip.sublayers?.last
            v.runtime.set("n", .int(19))
            v.updateNow()
            XCTAssertEqual(l.outgoingCount, 1)
            return [WeakBox(l, "CounterLayer"), WeakBox(eight, "digit")]
        }
        XCTAssertFalse(scheduledSweeps.isEmpty)
        let pending = scheduledSweeps
        scheduledSweeps = []
        for block in pending { block() }
        XCTAssertTrue(CounterSweeper.shared.isIdle)
    }

    func testPendingHostTextLayoutIsFreedBeforeItsFlush() throws {
        let id = "leak/pending-host-text"
        let registry = LoomHostText.shared
        defer { registry.unregister(id) }
        let string = NSAttributedString(string: "Hosted text", attributes: [.font: LoomFont.systemFont(ofSize: 13)])
        let host = try XCTUnwrap(LoomHostTextLayout(lines: [CTLineCreateWithAttributedString(string)], origins: [CGPoint(x: 0, y: 13)], size: CGSize(width: 90, height: 17), lineHeight: 17, string: string, paletteIdentity: LoomTheme.light.identity, supported: true))
        let generation = registry.register(id, host)
        weak var weakView: LoomView?
        weak var weakRoot: Element?
        weak var weakText: Element?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("state ink = \"#112233\"\nVStack { Text(spans: [[\"text\": \"Fallback\", \"host\": \"\(id)\", \"gen\": \(generation)]]).color(ink).id(\"hosted\") }")
            let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 200, height: 60), trust: .app)
            let element = try XCTUnwrap(view.element(id: "hosted"))
            XCTAssertEqual((element.textLayout as? TextBox)?.key.host?.generation, generation)
            registry.register(id, host)
            view.runtime.set("ink", .string("#334455"))
            view.updateNow()
            XCTAssertTrue(view.hasPendingUpdate)
            weakView = view; weakRoot = view.runtime.root; weakText = element
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakRoot)
        XCTAssertNil(weakText)
    }

    func testRuntimeScrollTransitionsMotionAndAccessibilityAreFreed() throws {
        try assertViewFreed(source, prelude: nil, size: NSSize(width: 300, height: 400)) { v, _ in
            v.onEmit = { _, _ in _ = v.metrics }
            v.onEmit = nil
            v.hostedViewsFollowScroll = true
            v.runtime.set("on", .bool(false))
            v.updateNow()
            if let scroll = v.firstScroll() {
                v.scroll(scroll, by: 300)
                v.scroll(scroll, toOffset: 0, animated: true)
            }
            v.updateNow()
            return [WeakBox(v.runtime, "LoomRuntime"), WeakBox(v.runtime.root, "root")]
        }

        try assertViewFreed("VStack { Text(\"Letters in a window\").color(.red).id(\"t\") }", prelude: nil) { v, _ in
            let e = try XCTUnwrap(v.element(withId: "t"))
            let letters = try XCTUnwrap(v.beginLetters(e))
            letters.setTransform(0, CATransform3DMakeRotation(0.4, 0, 0, 1))
            letters.end()
            let again = try XCTUnwrap(v.beginLetters(e))
            return [WeakBox(again, "LoomLetters"), WeakBox(again.layers.first, "letterLayer")]
        }

        try assertViewFreed("""
        import motion
        state reduce = false from motion.reduced()
        state level = 0
        Screen { VStack { Rect().frame(width: 100, height: 4).anchor(.leading).scale(x: level > 0 ? 1 : 0).background(level > 0 ? "red" : "secondary").animation(stiffness: 260, damping: 28, delay: level * 0.06).colorAnimation(.easeOut); Text(level > 0 ? "Weak" : "").contentTransition(reduce ? "fade" : "push") } }
        """, size: NSSize(width: 300, height: 400)) { v, _ in
            v.runtime.set("level", .int(1))
            v.updateNow()
            return [WeakBox(v.runtime, "runtime")]
        }

        try assertViewFreed("""
        state items = []
        ScrollView { List(spacing: 0) { for item in items key item.id { Rect().fill("#3366cc").frame(height: item.h).fillWidth() } } }
        """, prelude: nil, size: NSSize(width: 300, height: 400)) { v, _ in
            v.structuralAnimation = 0.2
            func rows(_ ids: [Int], tall: Int = -1) -> Value { .list(ids.map { .record(["id": .int($0), "h": .double($0 == tall ? 88 : 44)]) }) }
            v.runtime.set("items", rows(Array(0..<2000)))
            v.updateNow()
            v.runtime.set("items", rows([0, 1, 9999] + Array(2..<2000)))
            v.updateNow()
            v.runtime.set("items", rows([0, 1] + Array(3..<2000), tall: 5))
            v.updateNow()
            return [WeakBox(v.runtime, "runtime")]
        }

        try assertViewFreed("""
        state s = "remote"
        state p = 0
        ZStack { RadialProgress(s, progress: p, cutout: true).frame(width: 40, height: 40).background("#ffffff").id("r"); InfiniteProgress(nil).frame(width: 20, height: 20) }
        """, prelude: nil, size: NSSize(width: 100, height: 100)) { v, _ in
            v.runtime.set("s", .string("fetching"))
            v.runtime.set("p", .double(0.4))
            v.updateNow()
            let ticker = RadialTicker.ticker(for: v)
            XCTAssertNotNil(ticker)
            return [WeakBox(ticker, "RadialTicker"), WeakBox(v.element(id: "r")?.renderObject as? RadialProgressLayer, "RadialProgressLayer")]
        }

        try assertViewFreed("""
        state items = [["id": 1, "count": 3, "color": "#3478F6"], ["id": 2, "count": 1, "color": "#FF9500"]]
        ZStack { PieChart(items, text: "4 B").frame(width: 200, height: 200).id("c") }
        """, prelude: nil, size: NSSize(width: 200, height: 200)) { v, _ in
            let l = try XCTUnwrap(v.element(id: "c")?.renderObject as? PieChartLayer)
            l.hover(CGPoint(x: 30, y: 100))
            let sec = l.sublayers?.first?.sublayers?.first
            XCTAssertNotNil(sec)
            return [WeakBox(l, "PieChartLayer"), WeakBox(sec, "section")]
        }

        try assertViewFreed("""
        state x = 0
        state a = true
        VStack(spacing: 0) {
            Rect().frame(width: 40, height: 40).offset(x: x).animation(.spring).keyframes(scale: [1, 1.2, 1], duration: 1, repeat: true).onDrag { x = dx }.id("knob")
            if a { Rect().frame(width: 10, height: 10).matched("m") } else { Rect().frame(width: 20, height: 20).matched("m") }
            Button("Go") { withAnimation(0.3) { a.toggle() } }
        }
        """, prelude: nil, size: NSSize(width: 300, height: 400)) { v, w in
            let ax = v.accessibilityChildren()?.first as? NSAccessibilityElement
            v.gestureMouseDown(CGPoint(x: 150, y: 20))
            _ = v.gestureMouseDragged(CGPoint(x: 190, y: 20))
            _ = v.gestureMouseUp(CGPoint(x: 190, y: 20))
            v.runtime.set("a", .bool(false))
            v.updateNow()
            return [WeakBox(ax, "accessibility"), WeakBox(v.renderer, "renderer"), WeakBox(w, "window")]
        }

        try assertViewFreed("ScrollView { VStack(spacing: 0) { for i in range(60) { Text(\"Row \\(i)\").frame(height: 40).fillWidth().id(\"r\\(i)\") } } }", prelude: nil, size: NSSize(width: 300, height: 400)) { v, _ in
            XCTAssertTrue(v.reveal(id: "r40"))
            let scroll = try XCTUnwrap(v.firstScroll()?.renderObject as? ScrollLayer)
            XCTAssertNotNil(scroll.content.animationKeys()?.first { $0.hasPrefix(LoomView.revealKey) })
            let flash = scroll.content.sublayers?.first { $0.zPosition == 999 }
            XCTAssertNotNil(flash)
            return [WeakBox(scroll, "ScrollLayer"), WeakBox(flash, "flash")]
        }

        try assertViewFreed("""
        state on = true
        VStack {
            if on { Particles(engine: "spritekit", birthRate: 5, field: "noise").frame(width: 40, height: 40) }
            ZStack { Rect().frame(width: 4, height: 4) }.frame(width: 40, height: 40).replicate(3).particles(birthRate: 2).id("r")
            Rect().frame(width: 40, height: 40).fill("red").mask { Circle().frame(width: 20, height: 20) }
            Scene3D { Rect().frame(width: 10, height: 10).rotation3D(30) }.frame(width: 40, height: 40)
        }
        """, prelude: nil, size: NSSize(width: 300, height: 400)) { v, _ in
            let sprite = v.spriteViews.values.first
            let surface = (v.element(id: "r")?.renderObject as? LoomLayer)?.surface
            XCTAssertNotNil(sprite)
            XCTAssertNotNil(surface)
            v.runtime.set("on", .bool(false))
            v.updateNow()
            return [WeakBox(sprite, "sprite"), WeakBox(surface, "surface")]
        }

        weak var pendingView: LoomView?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("state late = false\nScrollView { VStack(spacing: 0) { for i in range(60) { Text(\"Row \\(i)\").frame(height: 40).fillWidth().id(\"r\\(i)\") }; if late { Text(\"Late\").frame(height: 40).id(\"late\") } } }")
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.updateNow()
            view.revealWhenReady(id: "never")
            view.revealWhenReady(id: "late")
            view.runtime.set("late", .bool(true))
            view.updateNow()
            XCTAssertTrue(view.pendingRevealScheduled)
            pendingView = view
        }
        drain { pendingView == nil }
        XCTAssertNil(pendingView)
    }

    func testEditorAndAgentHostAreFreed() throws {
        weak var weakEditor: LoomEditorView?
        weak var weakPreview: LoomView?
        weak var weakIndex: LoomCompletionIndex?
        autoreleasepool {
            let config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }), completion: LoomCompletionData(colorTokens: ["accent"]), save: { _ in })
            let editor = LoomEditorView(config)
            let w = makeWindow(editor.frame.size, style: [.titled])
            w.contentView = editor
            editor.type(".col")
            editor.setInspecting(true)
            editor.select(NSRange(location: 40, length: 0))
            _ = LoomCompletion.complete("Tex", cursor: 3, data: config.completion)
            weakIndex = LoomCompletionIndex.cachedIndex
            XCTAssertNotNil(weakIndex)
            weakEditor = editor; weakPreview = editor.preview
            w.contentView = nil
            w.close()
        }
        drain { weakEditor == nil && weakPreview == nil && weakIndex == nil && LoomCompletionIndex.cachedIndex == nil }
        XCTAssertNil(weakEditor)
        XCTAssertNil(weakPreview)
        XCTAssertNil(weakIndex)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-leak-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        weak var weakHost: LoomDirectoryHost?
        try autoreleasepool {
            let url = root.appendingPathComponent("s.loom")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try source.write(to: url, atomically: true, encoding: .utf8)
            let host = LoomDirectoryHost(bundled: { ["s": url] }, overrides: root.appendingPathComponent("o"), renderDirectory: root.appendingPathComponent("r"), prelude: nil, context: { LoomUIContext(theme: .light, localize: { $0 }) })
            let tools = LoomAgentTools(host: host)
            for _ in 0..<3 { XCTAssertEqual(tools.call("loom_render", ["id": "s", "actions": [["tap": "On"]]])["ok"] as? Bool, true) }
            weakHost = host
        }
        drain { weakHost == nil }
        XCTAssertNil(weakHost)
    }

    func testImageSourceRequestsAndInlineMediaAreFreed() throws {
        var imgSource: FakeImageSource? = FakeImageSource()
        imgSource?.synchronous = false
        try assertViewFreed("""
        ScrollView {
            VStack(spacing: 0) {
                Image("peer:0").frame(width: 32, height: 32)
                List(spacing: 0) { for i in range(300) { HStack(spacing: 0) { Image("peer:\\(i)").frame(width: 36, height: 36); Text("row \\(i)") }.frame(height: 50) } }.frame(height: 400)
            }
        }
        """, prelude: nil, size: NSSize(width: 300, height: 400), images: imgSource) { v, _ in
            if let scroll = v.firstScroll() { v.scroll(scroll, by: 300) }
            v.updateNow()
            v.theme = .dark
            for load in imgSource?.loads ?? [] { load.update(FakeImageSource.image(load.name), true) }
            XCTAssertGreaterThan(imgSource?.live ?? 0, 1)
            return []
        }
        drain { imgSource?.live == 0 }
        XCTAssertEqual(imgSource?.live, 0)
        XCTAssertGreaterThan(imgSource?.cancelled.count ?? 0, 1)
        let sourceBox = WeakBox(imgSource, "imageSource")
        imgSource = nil
        XCTAssertNil(sourceBox.value)

        weak var weakView: LoomView?
        var layers: [WeakBox] = []
        let preSource = FakeImageSource()
        preSource.synchronous = false
        CATransaction.flush()
        CATransaction.begin()
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            ScrollView {
                VStack(spacing: 0) {
                    Image("peer:0").frame(width: 32, height: 32)
                    ZStack { Image("peer:1").frame(width: 20, height: 20) }.opacity(0.5)
                    List(spacing: 0) { for i in range(100) { HStack(spacing: 0) { Image("peer:\\(i)").frame(width: 36, height: 36); Text("row \\(i)") }.frame(height: 50) } }.frame(height: 300)
                }
            }
            """)
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 400), images: preSource)
            view.updateNow()
            XCTAssertGreaterThan(preSource.live, 2)
            func collect(_ l: CALayer) { if l is LoomLayer { layers.append(WeakBox(l, "LoomLayer")) }; l.sublayers?.forEach(collect) }
            collect(view.content)
            weakView = view
        }
        XCTAssertNil(weakView)
        XCTAssertEqual(preSource.live, 0)
        CATransaction.commit()
        XCTAssertGreaterThan(layers.count, 20)
        XCTAssertEqual(layers.filter { $0.value != nil }.count, 0)

        let inline = LeakInlineSource()
        try assertViewFreed("VStack { Text { Span(\"a \"); Span(\"🤡\").emoji(\"lottie:x\") } }", prelude: nil, size: NSSize(width: 300, height: 100), images: inline) { v, _ in
            v.renderer.updateInlinePlayback(visible: v.bounds)
            XCTAssertNotNil(inline.media)
            return [WeakBox(inline.media, "inlineMedia")]
        }
    }

    func testInputsReorderShadersModalsAndTextMenuAreFreed() throws {
        var made: FakeRichInput?
        try assertViewFreed("""
        state text = "a"
        state entities = []
        VStack { TextField("p", text: $text).rich(["entities": entities]).id("r").onChange { entities = newValue.entities } }
        """, prelude: nil, context: RichInputRowTests.context { made = $0 }) { v, _ in
            XCTAssertTrue(v.focusField(id: "r"))
            made?.changed(.record(["text": .string("ab"), "entities": .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(1)])])]))
            v.updateNow()
            XCTAssertEqual(v.runtime.value(of: "entities"), .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(1)])]))
            let ref = WeakBox(made, "FakeRichInput")
            made = nil
            XCTAssertNotNil(ref.value)
            return [ref]
        }

        let reorderSource = """
        state items = [["id": 1], ["id": 2], ["id": 3]]
        ScrollView { VStack(spacing: 0) { for item in items key item.id { Text("row \\(item.id)").frame(height: 40).fillWidth().onTap { emit("open", item.id) } }.onMove { emit("move", from, to) } }.background(.card).cornerRadius(20).clip() }
        """
        for dropped in [true, false] {
            try assertViewFreed(reorderSource, prelude: nil, size: NSSize(width: 300, height: 400)) { v, w in
                v.onEmit = { _, _ in _ = v.metrics }
                v.mouseDown(with: self.mouse(.leftMouseDown, in: v, window: w, at: CGPoint(x: 100, y: 20)))
                v.mouseDragged(with: self.mouse(.leftMouseDragged, in: v, window: w, at: CGPoint(x: 100, y: 50)))
                v.mouseDragged(with: self.mouse(.leftMouseDragged, in: v, window: w, at: CGPoint(x: 100, y: 100)))
                let refs = [WeakBox(v.reorder?.lift?.host, "lift"), WeakBox(v.renderer.reorderGap, "gap")]
                XCTAssertNotNil(refs[0].value)
                XCTAssertNotNil(refs[1].value)
                if dropped {
                    v.mouseUp(with: self.mouse(.leftMouseUp, in: v, window: w, at: CGPoint(x: 100, y: 100)))
                    self.drain { v.reorder == nil }
                    XCTAssertNil(v.reorder)
                }
                v.onEmit = nil
                return refs
            }
        }

        if LoomShaders.isAvailable {
            weak var weakState: LoomShaderState?
            let live = LoomShaders.live
            let doc = try LoomCompiler.compile("state on = true\nVStack { if on { Text(\"a\").shader(\"shimmer\", animated: true); MetalView(\"aurora\").frame(width: 40, height: 40) } }")
            let w = makeWindow(NSSize(width: 200, height: 200))
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            w.contentView = view
            autoreleasepool {
                view.updateNow()
                drain { LoomShaders.live == live + 2 }
                var found: LoomShaderState?
                view.runtime.root.forEachDescendant { if found == nil { found = ($0.renderObject as? LoomLayer)?.shader } }
                weakState = found
                XCTAssertEqual(LoomShaders.live, live + 2)
                view.runtime.set("on", .bool(false))
                view.updateNow()
            }
            drain { weakState == nil && LoomShaders.live == live && !LoomShaderTicker.shared.isRunning }
            XCTAssertNil(weakState)
            XCTAssertEqual(LoomShaders.live, live)
            XCTAssertFalse(LoomShaderTicker.shared.isRunning)
            w.contentView = nil
            w.close()
        }

        var shown: [String] = []
        var textCtx = LoomUIContext(theme: .light, localize: { $0 })
        textCtx.textMenu = { view, menu in shown.append(menu.text); _ = view.menuEvent }
        textCtx.copyText = { _ in true }
        try assertViewFreed("VStack(spacing: 0) { Text(\"Some words here\").onLink { emit(\"link\", url) }.selectable() }", prelude: nil, size: NSSize(width: 300, height: 400), context: textCtx) { v, w in
            var text: Element?
            v.runtime.root.forEachDescendant { if $0.kind == .text { text = $0 } }
            let rect = try XCTUnwrap(text.flatMap { v.renderer.layerFrameInRoot($0) })
            v.rightMouseDown(with: self.mouse(.rightMouseDown, in: v, window: w, at: CGPoint(x: rect.minX + 2, y: rect.midY)))
            v.copy(nil)
            return [WeakBox(text, "text")]
        }
        XCTAssertEqual(shown, ["Some"])

        var modalRefs: [WeakBox] = []
        let doc = try LoomCompiler.compile(source)
        autoreleasepool {
            let main = makeWindow(NSSize(width: 500, height: 400))
            let child = makeWindow(NSSize(width: 200, height: 200))
            main.orderFront(nil); child.orderFront(nil)
            LoomModalOverlayPresentation.presentationParent = { [weak main, weak child] w in w === child ? main : nil }
            let overlayModal = LoomModalView.present(NSView(), size: NSSize(width: 120, height: 80), for: child, appear: .scaleCenter)
            modalRefs += [WeakBox(overlayModal, "overlayModal"), WeakBox(overlayModal?.overlayPresentation, "overlayPres"), WeakBox(overlayModal?.overlayPresentation?.window, "overlayWin")]
            overlayModal?.close()
            drain { overlayModal?.view.superview == nil }
            LoomModalOverlayPresentation.presentationParent = { _ in nil }
            child.close(); main.close()

            let w = makeWindow(NSSize(width: 500, height: 400))
            w.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
            let page = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            page.updateNow()
            let closed = LoomModalView.present(page, size: page.frame.size, in: w.contentView!)
            closed.onBackgroundClick = { [weak closed] in closed?.close() }
            closed.resize(NSSize(width: 320, height: 240))
            let open = LoomModalView.present(NSView(), size: NSSize(width: 200, height: 100), in: w.contentView!, appear: .scaleCenter)
            closed.close()
            let src = NSView(frame: NSRect(x: 10, y: 10, width: 80, height: 30))
            src.wantsLayer = true
            w.contentView!.addSubview(src)
            let morphed = LoomModalView.present(NSView(), size: NSSize(width: 200, height: 100), in: w.contentView!, morphFrom: { [weak src] in src })
            morphed.resize(NSSize(width: 220, height: 120))
            morphed.close()
            modalRefs += [WeakBox(closed, "closed"), WeakBox(open, "open"), WeakBox(morphed, "morphed"), WeakBox(page, "page"), WeakBox(w, "win")]
            drain { closed.view.superview == nil && morphed.view.superview == nil }
            w.contentView = nil; w.close()
        }
        drain { modalRefs.allSatisfy { $0.value == nil } }
        for box in modalRefs { XCTAssertNil(box.value, "\(box.label) leaked") }

        var fieldRefs: [WeakBox] = []
        autoreleasepool {
            let w = makeWindow(NSSize(width: 400, height: 200))
            w.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            let image = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
            let sStyle = LoomSearchField.Style(background: CGColor(gray: 0.9, alpha: 1), searchImage: image, clearImage: image, placeholder: "Search", textColor: .black, placeholderColor: NSColor.gray.cgColor)
            let idle = LoomSearchField(frame: NSRect(x: 10, y: 10, width: 300, height: 30), style: sStyle)
            let focused = LoomSearchField(frame: NSRect(x: 10, y: 50, width: 300, height: 30), style: sStyle)
            idle.install(in: w.contentView!); focused.install(in: w.contentView!)
            focused.onText = { [weak focused] _ in _ = focused }
            focused.change(state: .focus, animated: true); focused.setString("query"); focused.cancel(true)
            let tStyle = LoomTokenizedView.Style(background: NSColor.white.cgColor, grayBackground: NSColor.lightGray.cgColor, textColor: NSColor.black.cgColor, grayTextColor: NSColor.gray.cgColor, underSelectColor: NSColor.white.cgColor, accentColor: NSColor.blue.cgColor, accentSelectColor: NSColor.systemBlue.cgColor, redColor: NSColor.red.cgColor, clearImage: image, placeholder: "Search")
            let tok = LoomTokenizedView(frame: NSRect(x: 10, y: 90, width: 340, height: 30), style: tStyle)
            tok.install(in: w.contentView!)
            tok.onTokens = { [weak tok] _ in _ = tok }; tok.onText = { [weak tok] _ in _ = tok }; tok.onHeight = { [weak tok] _, _ in _ = tok }
            tok.addTokens((0..<20).map { LoomInputToken(id: Int64($0), title: "Peer \($0)") }, animated: true)
            tok.addTooltip(for: 3, text: "Can't be added"); tok.markAsFailed([3], animated: true)
            w.makeFirstResponder(tok.responder); tok.setString("query")
            tok.perform(command: #selector(NSResponder.deleteBackward(_:))); tok.removeTokens([1, 2], animated: true)
            fieldRefs = [WeakBox(idle, "idleSearch"), WeakBox(focused, "focusedSearch"), WeakBox(focused.input, "searchInput"), WeakBox(tok, "tokenized"), WeakBox(tok.input, "tokenizedInput"), WeakBox(w, "win")]
            drainMainQueue()
            w.contentView = nil; w.close()
        }
        drain { fieldRefs.allSatisfy { $0.value == nil } }
        for box in fieldRefs { XCTAssertNil(box.value, "\(box.label) leaked") }
    }

    func testSearchControlCaptureMaskCardFlipAndPendingAwaitsAreFreed() throws {
        var refs: [WeakBox] = []
        try autoreleasepool {
            let (w, view) = try SearchFieldTests().make("state q = \"\"\nSearchField(\"Find\", text: $q).id(\"q\")")
            let s = try XCTUnwrap(SearchFieldTests().search(view))
            s.change(state: .focus, animated: true); s.setString("abc"); view.updateNow()
            refs += [WeakBox(view, "searchView"), WeakBox(s, "LoomSearchField")]
            w.makeFirstResponder(nil); w.contentView = nil; w.close()
        }
        try autoreleasepool {
            let t = CaptureProtectionTests()
            let view = try t.makeView("VStack { Rect().frame(width: 40, height: 40).preventsCapture().id(\"r\") }")
            let mask = try t.waitForMask(try t.layer(view, "r"))
            XCTAssertNotNil(mask)
            refs += [WeakBox(view, "captureView"), WeakBox(mask, "captureMask")]
            t.tearDown()
        }
        try autoreleasepool {
            let t = CaptureProtectionTests()
            let view = try t.makeView("state side = true\nVStack { ZStack { if side { Rect().frame(width: 40, height: 40) } else { Rect().frame(width: 30, height: 30) } }.frame(width: 40, height: 40).contentTransition(\"flip\").id(\"c\") }")
            let host = try t.layer(view, "c")
            view.runtime.set("side", .bool(false)); view.updateNow()
            XCTAssertNotNil(LoomCardFlip.running(on: host))
            refs += [WeakBox(view, "flipView"), WeakBox(host, "flipHost"), WeakBox(host.superlayer?.superlayer, "flipOverlay")]
            t.tearDown()
        }
        drain { refs.allSatisfy { $0.value == nil } }
        for box in refs { XCTAssertNil(box.value, "\(box.label) leaked") }

        var heldCalls: [LoomCall] = []
        var cancelledCount = 0
        let api = LoomLibrary(name: "api", summary: "Leak test async library.", functions: [LoomFunction("wait", [], kind: .async, access: .public, summary: "Holds call.")])
        let libs = LoomLibraries.standard.merged(with: LoomLibraries([api]))
        libs.implementAsync("api.wait") { _, call in call.onCancel { cancelledCount += 1 }; heldCalls.append(call) }
        let doc1 = try LoomCompiler.compile("import api\nstate value = \"init\"\nexclusive on start() { value = await api.wait() }\nText(value)", libraries: libs, trust: .app)
        let doc2 = try LoomCompiler.compile("import api\nstate value = \"init\"\nexclusive on start() { value = await api.wait() }\nVStack { Text(value) }", libraries: libs, trust: .app)
        var awaitRefs: [WeakBox] = []
        autoreleasepool {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libs
            let view = LoomView(document: doc1, context: context, frame: NSRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
            let w = makeWindow(view.frame.size)
            w.contentView = view
            view.updateNow()
            let first = view.runtime
            XCTAssertTrue(view.handle("start"))
            XCTAssertEqual(view.runtime.pendingAwaitCount, 1)
            view.update(context: context, document: doc2)
            XCTAssertEqual(cancelledCount, 1)
            XCTAssertTrue(heldCalls[0].isCancelled)
            heldCalls[0].reply(.string("stale"))
            XCTAssertTrue(view.handle("start"))
            XCTAssertEqual(view.runtime.pendingAwaitCount, 1)
            awaitRefs = [WeakBox(view, "view"), WeakBox(first, "firstRuntime"), WeakBox(view.runtime, "secondRuntime")]
            w.contentView = nil; w.close()
        }
        drain { awaitRefs.allSatisfy { $0.value == nil } }
        for box in awaitRefs { XCTAssertNil(box.value, "\(box.label) leaked") }
        XCTAssertEqual(cancelledCount, 2)
        heldCalls.last?.reply(.string("afterClose"))
        drainMainQueue()
    }

    private func mallocBlocks() -> Int {
        var s = malloc_statistics_t()
        malloc_zone_statistics(nil, &s)
        return Int(s.blocks_in_use)
    }

    private func tickView(_ source: String) throws -> (LoomView, NSWindow) {
        let w = makeWindow(NSSize(width: 300, height: 400))
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        w.contentView = view
        view.updateNow()
        return (view, w)
    }

    func testHandleLoopAndTextUpdatesKeepMallocBlocksBounded() throws {
        let (view, w) = try tickView("state n = 0\non tick(dt) { n += 1 }\nText(\"hello\")")
        for _ in 0..<200 { autoreleasepool { _ = view.handle("tick", [.double(0.008)]) } }
        let before = mallocBlocks()
        for _ in 0..<3000 { autoreleasepool { _ = view.handle("tick", [.double(0.008)]) } }
        XCTAssertEqual(view.runtime.value(of: "n"), .int(3200))
        XCTAssertLessThan(mallocBlocks() - before, 600)
        w.contentView = nil; w.close(); drainMainQueue()

        let (tv, tw) = try tickView("state n = 0\non tick(dt) { n += 1 }\nVStack { Text(\"\\(n % 40)\"); HStack { Text(\"row\"); Text(\"\\(n % 7) of 7\").bold() } }")
        func run(_ count: Int) {
            for _ in 0..<count {
                autoreleasepool {
                    _ = tv.handle("tick", [.double(0.008)])
                    while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {}
                }
            }
        }
        func settle() {
            for _ in 0..<3 { autoreleasepool { CATransaction.flush(); drainMainQueue(); while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {} } }
        }
        run(9000); settle()
        var samples = [mallocBlocks()]
        for _ in 0..<7 { run(1000); settle(); samples.append(mallocBlocks()) }
        tw.contentView = nil; tw.close(); drainMainQueue()
        let growth = zip(samples.dropFirst(), samples).map { $0 - $1 }.sorted()
        XCTAssertLessThan(growth[growth.count / 4], 200)
    }

    private func drain(timeout: TimeInterval = 5, until condition: () -> Bool) {
        autoreleasepool { CATransaction.flush() }
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
    }

    private func drainMainQueue() {
        let exp = expectation(description: "main queue drain")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 5)
    }
}
