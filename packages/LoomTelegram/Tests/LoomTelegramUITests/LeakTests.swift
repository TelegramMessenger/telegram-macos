import AppKit
import CoreText
import XCTest
@testable import LoomCompiler
import LoomCore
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

    func testLinearProgressBarIsFreedWhilePlaying() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state pb = ["duration": 10, "offset": 2, "speed": 1]
            VStack { Slider(0.3, lineWidth: 2).linear(["ranges": [[0, 1]], "align": "center"]).playback(pb).frame(width: 200, height: 2).id("bar") }
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 50))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            weakView = v
            weakLayer = v.element(id: "bar")?.renderObject as? CALayer
            XCTAssertNotNil((weakLayer as? BarLayer)?.linear)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "linear BarLayer leaked")
    }

    func testTimePickerAndItsFocusedFieldAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakPicker: NSView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state time = ["hours": 9, "minutes": 5, "seconds": 30]
            VStack { TimePicker(time: time).frame(width: 120, height: 30).glass(radius: 16).id("t").onChange { time = newValue } }
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 50))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            XCTAssertTrue(v.focusField(id: "t"))
            weakView = v
            weakPicker = window.firstResponder as? LoomTimePickerView
            XCTAssertNotNil(weakPicker)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakPicker == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakPicker, "LoomTimePickerView leaked")
    }

    func testCodeFieldAndItsFocusedCellsAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakField: LoomCodeFieldView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state code = "12"
            VStack { CodeField(count: 5, code: $code).id("code").onTap { code = "" } }
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 50))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            XCTAssertTrue(v.focusField(id: "code"))
            weakView = v
            weakField = window.firstResponder as? LoomCodeFieldView
            XCTAssertNotNil(weakField)
            weakField?.type(3)
            weakField?.delete()
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakField == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakField, "LoomCodeFieldView leaked")
    }

    func testNativeChartsAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakChart: ChartLayer?
        weak var weakPreview: ChartPreviewLayer?
        weak var weakLegend: ChartLegendLayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state r = [0.1, 0.9]
            state v = ["y0", "y1"]
            state xs = [1704067200, 1704153600, 1704240000, 1704326400]
            state ss = [
                ["id": "y0", "name": "Joined", "color": "#34C759", "values": [10, 25, 18, 40]],
                ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [3, 6, 4, 8]]
            ]
            VStack(spacing: 8) {
                Chart(type: .line, series: ss, x: xs, range: $r, visible: $v, animated: true).id("c")
                ChartPreview(type: .line, series: ss, x: xs, range: $r, visible: $v).id("p")
                ChartLegend(series: ss, visible: $v).id("l")
            }
            """).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 420, height: 360))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            weakView = v
            weakChart = v.element(id: "c")?.renderObject as? ChartLayer
            weakPreview = v.element(id: "p")?.renderObject as? ChartPreviewLayer
            weakLegend = v.element(id: "l")?.renderObject as? ChartLegendLayer
            XCTAssertNotNil(weakChart)
            XCTAssertNotNil(weakPreview)
            XCTAssertNotNil(weakLegend)
            weakChart?.hover(at: CGPoint(x: 200, y: 120))
            _ = weakLegend?.toggle(index: 1)
            weakChart?.applyInteractiveRange(0.15...0.75, dragging: true)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakChart == nil && weakPreview == nil && weakLegend == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakChart, "ChartLayer leaked")
        XCTAssertNil(weakPreview, "ChartPreviewLayer leaked")
        XCTAssertNil(weakLegend, "ChartLegendLayer leaked")
    }

    func testVerticalSliderClosedMidDragIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state v = 0.5
            ZStack(alignment: .topLeading) { Slider(value: $v, step: 0.1, vertical: true).padding(h: 6, v: 11).frame(width: 30, height: 100).id("volume") }.frame(width: 60, height: 140)
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 60, height: 140))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let e = try XCTUnwrap(v.element(id: "volume"))
            let layer = try XCTUnwrap(e.renderObject as? BarLayer)
            weakView = v
            weakLayer = layer
            let r = v.rect(of: e)
            let knob = CGPoint(x: r.minX + layer.knob.frame.midX, y: r.minY + layer.knob.frame.midY)
            func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            v.mouseDown(with: mouse(.leftMouseDown, knob))
            v.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: knob.x, y: knob.y - 12)))
            let wheel = try XCTUnwrap(NSEvent(cgEvent: try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 6, wheel2: 0, wheel3: 0))))
            v.scrollWheel(with: wheel, at: CGPoint(x: r.midX, y: r.midY))
            XCTAssertTrue(v.renderer.hasVerticalSlider)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "vertical BarLayer leaked")
    }

    func testCountingFireTimerIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLayer: FireTimerLayer?
        weak var weakArc: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state deadline = 0
            VStack { FireTimer(deadline: deadline, timeout: 30, colors: ["green", "red"], disc: 36).id("timer").onChange { emit("timer", newValue) } }
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.runtime.set("deadline", .double(Date().timeIntervalSince1970 + 20))
            v.updateNow()
            let layer = v.element(id: "timer")?.renderObject as? FireTimerLayer
            XCTAssertEqual(layer?.painter.isRunning, true)
            XCTAssertNotNil(layer?.wakeAt)
            weakView = v
            weakLayer = layer
            weakArc = layer?.arcLayer
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil && weakArc == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "FireTimerLayer leaked")
        XCTAssertNil(weakArc, "fire timer ring layer leaked")
        XCTAssertTrue(FireTimerPainter.idle, "the freed timer left a paint scheduled")
    }

    func testCountingFireTimerViewIsFreed() throws {
        weak var weakView: LoomFireTimerView?
        weak var weakLayer: FireTimerLayer?
        autoreleasepool {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            let timer = LoomFireTimerView(frame: NSRect(x: 0, y: 0, width: 45, height: 45))
            host.addSubview(timer)
            timer.updateValue = { [weak timer] _ in _ = timer }
            timer.reachedTimeout = { [weak timer] in timer?.isHidden = true }
            timer.update(color: .white, timeout: 30, deadlineTimestamp: Date().timeIntervalSince1970 + 20)
            XCTAssertTrue(timer.isCounting)
            XCTAssertTrue(timer.timer.painter.isRunning)
            weakView = timer
            weakLayer = timer.timer
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil }
        XCTAssertNil(weakView, "LoomFireTimerView leaked")
        XCTAssertNil(weakLayer, "its FireTimerLayer leaked")
        XCTAssertTrue(FireTimerPainter.idle, "the freed timer view left a paint scheduled")
    }

    func testGlassSegmentsAndTheirLensAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        weak var weakLens: LoomLensLayers?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state picked = 0
            VStack { Segments(titles: ["A", "B", "C"], selected: picked).frame(width: 300).onChange { picked = newValue }.id("s") }
            """, prelude: LoomPrelude.telegram).encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 100))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let e = try XCTUnwrap(v.element(id: "s"))
            let l = try XCTUnwrap(e.renderObject as? SegmentsLayer)
            l.press(at: CGPoint(x: l.slotFrames[2].midX, y: 20))
            _ = l.release(at: CGPoint(x: l.slotFrames[2].midX, y: 20))
            weakView = v
            weakLayer = l
            weakLens = l.lens.layers
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil && weakLens == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "SegmentsLayer leaked")
        XCTAssertNil(weakLens, "segments lens leaked")
    }

    func testMediaSpoilerDustIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakDust: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("state revealed = false\nZStack { Rect().frame(width: 200, height: 120) ZStack { Rect().frame(width: 80, height: 30).cornerRadius(15) }.particles(style: \"spoiler\", revealed: revealed).fillWidth().fillHeight().id(\"d\") }").encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200), trust: .app)
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            v.runtime.set("revealed", .bool(true))
            v.updateNow()
            weakDust = (v.element(id: "d")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomMediaDustLayer }
            XCTAssertNotNil(weakDust)
            weakView = v
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakDust == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakDust, "media dust leaked")
    }

    func testShimmerSweepAndGlareAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakShimmer: CALayer?
        weak var weakGlare: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("VStack { Rect().cornerRadius(4).gradient(type: \"shimmer\", colors: [\"#74839133\", \"#748391@0.35\", \"clear\"], outside: \"#00000099\").frame(width: 200, height: 24).id(\"s\") Rect().cornerRadius(4).gradient(type: \"shimmer\", colors: [\"clear\", \"#ffffff@0.3\"], static: true).frame(width: 100, height: 40).id(\"g\") }").encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 100))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            weakShimmer = (v.element(id: "s")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomShimmerBandLayer }
            weakGlare = (v.element(id: "g")?.renderObject as? CALayer)?.sublayers?.first { $0 is LoomShimmerBandLayer }
            XCTAssertNotNil(weakShimmer)
            XCTAssertNotNil(weakGlare)
            weakView = v
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakShimmer == nil && weakGlare == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakShimmer, "shimmer layer leaked")
        XCTAssertNil(weakGlare, "glare layer leaked")
    }

    func testGlassGroupIsFreedWithItsView() throws {
        try assertGlassGroupIsFreedWithItsView(retire: false)
    }

    func testRetiredGlassGroupIsFreedWithItsView() throws {
        try assertGlassGroupIsFreedWithItsView(retire: true)
    }

    func testGlassGroupWithPendingPlacementIsFreedWithItsView() throws {
        try assertGlassGroupIsFreedWithItsView(retire: false, pendingPlacement: true)
    }

    func testPressedGlassGroupIsFreedWithItsView() throws {
        try assertGlassGroupIsFreedWithItsView(retire: false, pressed: true)
    }

    func testPressedGlassGroupWithPendingPlacementIsFreedWithItsView() throws {
        try assertGlassGroupIsFreedWithItsView(retire: false, pendingPlacement: true, pressed: true)
    }

    func testPressedGlassGroupIsFreedAfterExplicitDetach() throws {
        try assertGlassGroupIsFreedWithItsView(retire: true, pressed: true)
    }

    private func assertGlassGroupIsFreedWithItsView(retire: Bool, pendingPlacement: Bool = false, pressed: Bool = false) throws {
        final class Hosted: LoomHostedGlass {
            let view = NSView()
            func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
        }
        final class Group: LoomHostedGlassGroup {
            let view = NSView()
            func add(_ glass: LoomHostedGlass) { view.addSubview(glass.view) }
            func remove(_ glass: LoomHostedGlass) { glass.view.removeFromSuperview() }
            func setOrder(_ glasses: [LoomHostedGlass]) -> Bool {
                view.subviews = glasses.map(\.view)
                return true
            }
            func place(_ glass: LoomHostedGlass, frame: CGRect, transition: LoomGlassTransition?) -> [CALayer] {
                glass.view.frame = frame
                return [glass.view.layer].compactMap { $0 }
            }
            func press(_ glass: LoomHostedGlass, transform: CATransform3D, spring: LoomSpring?) {}
            func layout(size: CGSize) { view.frame = CGRect(origin: .zero, size: size) }
        }
        weak var weakView: LoomView?
        weak var weakBlend: NSView?
        weak var weakTiers: NSView?
        weak var weakMember: NSView?
        weak var weakMemberElement: Element?
        weak var weakMemberLayer: LoomLayer?
        weak var weakSlot: LoomHostedGlassGroupSlot?
        weak var weakMemberSlot: LoomHostedGlassSlot?
        weak var weakTier: LoomGlassTier?
        weak var weakInteractiveGlass: NSView?
        weak var weakInteractiveSlot: LoomHostedGlassSlot?
        var scheduled: DispatchWorkItem?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state on = true
            state width = 40
            VStack {
                if on {
                    HStack(spacing: 2) {
                        ZStack {}.frame(width: width, height: 40).glass(radius: 20)
                            .animation(duration: 0.5, curve: "easeOut", delay: 0.1).id("m")
                        ZStack {}.frame(width: 80, height: 40).glass(radius: 20, interactive: true).onTap { }.id("i")
                    }.glassGroup(spacing: 5).transition("|shrink/0.2").id("blend")
                    HStack(spacing: 10) {
                        ZStack { ZStack {}.frame(width: 40, height: 40).glass(radius: 20).id("pooled") }
                            .pressScale(1.1).id("card")
                    }.glassGroup().id("tiers")
                }
            }
            """, prelude: LoomPrelude.telegram).encoded())
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.makeGlass = { _ in Hosted() }
            context.makeGlassGroup = { _ in Group() }
            let v = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 120))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let blend = try XCTUnwrap((v.element(id: "blend")?.renderObject as? LoomLayer)?.surface?.glassGroup)
            let tiers = try XCTUnwrap((v.element(id: "tiers")?.renderObject as? LoomLayer)?.surface?.glassGroup)
            let member = try XCTUnwrap((v.element(id: "m")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            XCTAssertEqual(blend.tiers.count, 1)
            let tier = try XCTUnwrap(blend.tiers.first)
            XCTAssertEqual(tier.members.count, 2)
            XCTAssertTrue(member.group === tier)
            weakBlend = tier.group.view
            weakTiers = tiers.tiers.first?.group.view
            weakMember = member.glass.view
            weakMemberElement = v.element(id: "m")
            weakMemberLayer = weakMemberElement?.renderObject as? LoomLayer
            weakSlot = blend
            weakMemberSlot = member
            weakTier = tier
            if pendingPlacement {
                v.renderer.glassPlacementClock = { 100 }
                v.renderer.scheduleGlassPlacement = { _, work in scheduled = work }
                v.runtime.set("width", .int(60))
                v.updateNow()
                let work = try XCTUnwrap(scheduled)
                XCTAssertTrue(member.pendingPlacement?.work === work)
                XCTAssertFalse(work.isCancelled)
            }
            if pressed {
                let interactive = try XCTUnwrap(v.element(id: "i"))
                let layer = try XCTUnwrap(interactive.renderObject as? LoomLayer)
                let slot = try XCTUnwrap(layer.surface?.hostedGlass)
                let rect = v.rect(of: interactive)
                let point = v.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
                v.mouseDown(with: event)
                XCTAssertNotNil(slot.pressTransform)
                weakInteractiveGlass = slot.glass.view
                weakInteractiveSlot = slot

                let card = try XCTUnwrap(v.element(id: "card")?.renderObject as? LoomLayer)
                let pooledLayer = try XCTUnwrap(v.element(id: "pooled")?.renderObject as? LoomLayer)
                let pooled = try XCTUnwrap(pooledLayer.surface?.hostedGlass)
                XCTAssertNotNil(pooled.group)
                LoomView.pressScale(card, 1.1, true)
                v.renderer.pressGlassGroups(card, scale: 1.1, on: true)
                XCTAssertEqual(pooled.placementPressScale, 1.1)
            }
            if retire {
                v.runtime.set("on", .bool(false))
                v.updateNow()
                XCTAssertTrue(blend.tiers.isEmpty)
                XCTAssertNil(member.group)
                XCTAssertNil(member.host.superview)
                XCTAssertTrue(v.renderer.liveGlassGroups.values.allSatisfy { !$0.blends })
            }
            weakView = v
            window.contentView = nil
            window.close()
        }
        drain {
            weakView == nil && weakBlend == nil && weakTiers == nil && weakMember == nil &&
            weakMemberElement == nil && weakMemberLayer == nil && weakSlot == nil &&
            weakMemberSlot == nil && weakTier == nil && weakInteractiveGlass == nil &&
            weakInteractiveSlot == nil
        }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakBlend, "blending glass group container leaked")
        XCTAssertNil(weakTiers, "pooled glass group container leaked")
        XCTAssertNil(weakMember, "grouped hosted glass leaked")
        XCTAssertNil(weakMemberElement, "glass member element leaked")
        XCTAssertNil(weakMemberLayer, "glass member layer leaked")
        XCTAssertNil(weakSlot, "blending glass group slot leaked")
        XCTAssertNil(weakMemberSlot, "grouped glass slot leaked")
        XCTAssertNil(weakTier, "blending glass tier leaked")
        XCTAssertNil(weakInteractiveGlass, "pressed hosted glass leaked")
        XCTAssertNil(weakInteractiveSlot, "pressed hosted glass slot leaked")
        withExtendedLifetime(scheduled) {}
    }

    func testHostedGlassIsFreedWithItsView() throws {
        final class Hosted: LoomHostedGlass {
            let view = NSView()
            func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) { view.frame = CGRect(origin: .zero, size: size) }
        }
        weak var weakView: LoomView?
        weak var weakHost: NSView?
        weak var weakPooled: NSView?
        weak var weakGlass: NSView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("""
            state on = true
            VStack { if on { ZStack {}.frame(width: 80, height: 40).glass(radius: 999, appearance: "dark").id("p") } ZStack { Text("Hi") }.frame(width: 120, height: 40).glass(radius: 999, interactive: true).onTap { }.id("g") }
            """, prelude: LoomPrelude.telegram).encoded())
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.makeGlass = { _ in Hosted() }
            let v = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 120))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let slot = try XCTUnwrap((v.element(id: "g")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            let pooled = try XCTUnwrap((v.element(id: "p")?.renderObject as? LoomLayer)?.surface?.hostedGlass)
            v.runtime.set("on", .bool(false))
            v.updateNow()
            let e = try XCTUnwrap(v.element(id: "g"))
            let p = v.convert(CGPoint(x: e.frame.midX, y: e.frame.midY), to: nil)
            v.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            weakView = v
            weakHost = slot.host
            weakPooled = pooled.host
            weakGlass = slot.glass.view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakHost == nil && weakPooled == nil && weakGlass == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakHost, "hosted glass container leaked")
        XCTAssertNil(weakPooled, "pooled hosted glass leaked")
        XCTAssertNil(weakGlass, "hosted glass view leaked")
    }

    func testCounterWithLeavingDigitsIsFreedBeforeItsSweep() throws {
        let originalSchedule = CounterSweeper.shared.schedule
        var scheduledSweeps: [() -> Void] = []
        CounterSweeper.shared.schedule = { _, block in scheduledSweeps.append(block) }
        defer {
            CounterSweeper.shared.schedule = originalSchedule
            for block in scheduledSweeps { block() }
        }
        weak var weakView: LoomView?
        weak var weakLayer: CounterLayer?
        weak var weakGlyph: CALayer?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("state n = 18\nVStack { Text(\"\\(n)\").counter().id(\"c\") }").encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 60))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let l = try XCTUnwrap(v.element(id: "c")?.renderObject as? CounterLayer)
            let eight = l.clip.sublayers?.last
            v.runtime.set("n", .int(19))
            v.updateNow()
            XCTAssertEqual(l.outgoingCount, 1)
            weakView = v
            weakLayer = l
            weakGlyph = eight
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil && weakGlyph == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "CounterLayer kept alive by its pending sweep")
        XCTAssertNil(weakGlyph, "leaving counter digit leaked")
        XCTAssertFalse(scheduledSweeps.isEmpty)
        let pending = scheduledSweeps
        scheduledSweeps = []
        for block in pending { block() }
        XCTAssertTrue(CounterSweeper.shared.isIdle)
    }

    func testPendingTextRollIsFreedWithItsView() throws {
        weak var weakView: LoomView?
        weak var weakRoll: TextRoll?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("VStack { Text(\"+12.5 GRAM\").roll(pending: true, at: 0).id(\"t\") }").encoded())
            let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 60))
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            let roll = try XCTUnwrap((v.element(id: "t")?.renderObject as? TextLayer)?.roll)
            weakView = v
            weakRoll = roll
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakRoll == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakRoll, "TextRoll leaked")
    }

    func testPendingHostTextLayoutIsFreedBeforeItsFlush() throws {
        let id = "leak/pending-host-text"
        let registry = LoomHostText.shared
        defer { registry.unregister(id) }
        let string = NSAttributedString(string: "Hosted text", attributes: [.font: NSFont.systemFont(ofSize: 13)])
        let host = try XCTUnwrap(LoomHostTextLayout(lines: [CTLineCreateWithAttributedString(string)], origins: [CGPoint(x: 0, y: 13)],
                                                   size: CGSize(width: 90, height: 17), lineHeight: 17, string: string,
                                                   paletteIdentity: LoomTheme.light.identity, supported: true))
        let generation = registry.register(id, host)
        weak var weakView: LoomView?
        weak var weakRoot: Element?
        weak var weakText: Element?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state ink = "#112233"
            VStack {
                Text(spans: [["text": "Fallback", "host": "\(id)", "gen": \(generation)]]).color(ink).id("hosted")
            }
            """)
            let view = LoomView(document: doc, frame: CGRect(x: 0, y: 0, width: 200, height: 60), trust: .app)
            let element = try XCTUnwrap(view.element(id: "hosted"))
            XCTAssertEqual((element.textLayout as? TextBox)?.key.host?.generation, generation)
            XCTAssertFalse(view.hasPendingUpdate)
            registry.register(id, host)
            view.runtime.set("ink", .string("#334455"))
            view.updateNow()
            XCTAssertTrue(view.hasPendingUpdate)
            XCTAssertEqual((element.textLayout as? TextBox)?.key.host?.generation, generation)
            weakView = view
            weakRoot = view.runtime.root
            weakText = element
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakRoot)
        XCTAssertNil(weakText)
    }

    func testViewRuntimeAndElementsAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakRuntime: LoomRuntime?
        weak var weakRoot: Element?
        try autoreleasepool {
            let doc = try LoomCompiler.compile(source)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.onEmit = { _, _ in _ = view.metrics }
            view.onEmit = nil
            window.contentView = view
            view.updateNow()
            view.runtime.set("on", .bool(false))
            view.updateNow()
            if let scroll = view.firstScroll() { view.scroll(scroll, by: 300) }
            view.updateNow()
            weakView = view
            weakRuntime = view.runtime
            weakRoot = view.runtime.root
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakRuntime == nil && weakRoot == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakRuntime, "LoomRuntime leaked")
        XCTAssertNil(weakRoot, "element tree leaked")
    }

    func testViewWithAnOpenDropSessionIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakCard: Element?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("state on = false\nZStack { if on { Rect().frame(width: 100, height: 100).onDropHover { }.onDrop { } } }.frame(width: 300, height: 200).onDropHover { on = hovering }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            window.contentView = view
            view.updateNow()
            let drag = DropTestDraggingInfo(files: ["/tmp/a.jpg"], location: view.convert(CGPoint(x: 150, y: 100), to: nil), window: window)
            _ = view.draggingEntered(drag)
            weakCard = view.dropSession?.targets.last?.element
            XCTAssertNotNil(weakCard)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakCard == nil }
        XCTAssertNil(weakView, "LoomView with a drop session leaked")
        XCTAssertNil(weakCard, "drop target leaked")
    }

    func testLiveTextAndGroupMasksAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLive: CALayer?
        weak var weakMask: CALayer?
        try autoreleasepool {
            let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0.58, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            let icon = ctx.makeImage()!
            var theme = LoomTheme.light
            theme.images = { $0 == "icon.x" ? icon : nil }
            let doc = try LoomCompiler.compile("Screen { Card { Row(id: \"a\") { RowIcon(name: \"icon.x\"); Text(\"Reset\").color(.red) } } }", prelude: LoomPrelude.telegram)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: theme, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            var live: CALayer?
            var mask: CALayer?
            view.runtime.root.forEachDescendant {
                if let l = $0.renderObject as? TextLayer { live = l.sublayers?.first { $0 is LiveTextLayer } }
                if let l = $0.renderObject as? LoomLayer, l.mask is LoomGroupMask { mask = l.mask }
            }
            XCTAssertNotNil(live)
            XCTAssertNotNil(mask)
            weakView = view
            weakLive = live
            weakMask = mask
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLive == nil && weakMask == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLive, "live text layer leaked")
        XCTAssertNil(weakMask, "group mask leaked")
    }

    func testActiveLettersAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLetters: LoomLetters?
        weak var weakLetter: CALayer?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("VStack { Text(\"Letters in a window\").color(.red).id(\"t\") }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            window.contentView = view
            view.updateNow()
            let e = try XCTUnwrap(view.element(withId: "t"))
            let host = try XCTUnwrap(e.renderObject as? TextLayer)
            let hadLive = host.sublayers?.contains { $0 is LiveTextLayer } == true
            let letters = try XCTUnwrap(view.beginLetters(e))
            XCTAssertTrue(host.sublayers?.filter { $0 is LiveTextLayer }.allSatisfy { $0.isHidden } ?? true)
            letters.setTransform(0, CATransform3DMakeRotation(0.4, 0, 0, 1))
            letters.end()
            XCTAssertTrue(host.sublayers?.filter { $0 is LiveTextLayer }.allSatisfy { !$0.isHidden } ?? true)
            XCTAssertEqual(host.sublayers?.contains { $0 is LiveTextLayer } == true, hadLive)
            let again = try XCTUnwrap(view.beginLetters(e))
            weakView = view
            weakLetters = again
            weakLetter = again.layers.first
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLetters == nil && weakLetter == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLetters, "letters leaked")
        XCTAssertNil(weakLetter, "letter layer leaked")
    }

    func testMotionSourceAndTransitionsAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakRuntime: LoomRuntime?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            import motion
            state reduce = false from motion.reduced()
            state level = 0
            Screen { VStack { Rect().frame(width: 100, height: 4).anchor(.leading).scale(x: level > 0 ? 1 : 0).background(level > 0 ? "red" : "secondary").animation(stiffness: 260, damping: 28, delay: level * 0.06).colorAnimation(.easeOut); Text(level > 0 ? "Weak" : "").contentTransition(reduce ? "fade" : "push") } }
            """, prelude: LoomPrelude.telegram)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            view.runtime.set("level", .int(1))
            view.updateNow()
            weakView = view
            weakRuntime = view.runtime
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakRuntime == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakRuntime, "runtime leaked through the motion source")
    }

    func testAnimatedListUpdatesAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakRuntime: LoomRuntime?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state items = []
            ScrollView { List(spacing: 0) { for item in items key item.id { Rect().fill("#3366cc").frame(height: item.h).fillWidth() } } }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.structuralAnimation = 0.2
            window.contentView = view
            func rows(_ ids: [Int], tall: Int = -1) -> Value { .list(ids.map { .record(["id": .int($0), "h": .double($0 == tall ? 88 : 44)]) }) }
            view.runtime.set("items", rows(Array(0..<2000)))
            view.updateNow()
            view.runtime.set("items", rows([0, 1, 9999] + Array(2..<2000)))
            view.updateNow()
            view.runtime.set("items", rows([0, 1] + Array(3..<2000), tall: 5))
            view.updateNow()
            weakView = view
            weakRuntime = view.runtime
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakRuntime == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakRuntime, "LoomRuntime leaked")
    }

    func testProgressTransitionsAndTheirTickerAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakTicker: RadialTicker?
        weak var weakLayer: RadialProgressLayer?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state s = "remote"
            state p = 0
            ZStack { RadialProgress(s, progress: p, cutout: true).frame(width: 40, height: 40).background("#ffffff").id("r"); InfiniteProgress(nil).frame(width: 20, height: 20) }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            window.contentView = view
            view.runtime.set("s", .string("fetching"))
            view.runtime.set("p", .double(0.4))
            view.updateNow()
            weakTicker = RadialTicker.ticker(for: view)
            weakLayer = view.element(id: "r")?.renderObject as? RadialProgressLayer
            XCTAssertNotNil(weakTicker)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil && weakTicker == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "RadialProgressLayer leaked")
        XCTAssertNil(weakTicker, "RadialTicker leaked")
    }

    func testPieChartAndItsHoverAnimationsAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLayer: PieChartLayer?
        weak var weakSection: CALayer?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state items = [["id": 1, "count": 3, "color": "#3478F6"], ["id": 2, "count": 1, "color": "#FF9500"]]
            ZStack { PieChart(items, text: "4 B").frame(width: 200, height: 200).id("c") }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            window.contentView = view
            view.updateNow()
            let layer = view.element(id: "c")?.renderObject as? PieChartLayer
            layer?.hover(CGPoint(x: 30, y: 100))
            weakLayer = layer
            weakSection = layer?.sublayers?.first?.sublayers?.first
            XCTAssertNotNil(weakSection)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakLayer == nil && weakSection == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakLayer, "PieChartLayer leaked")
        XCTAssertNil(weakSection, "PieChart section leaked")
    }

    func testListAnimationsThatNeverFinishDoNotKeepTheView() throws {
        weak var weakView: LoomView?
        weak var weakRuntime: LoomRuntime?
        var animated = 0
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state items = []
            ScrollView { List(spacing: 0) { for item in items key item.id { Rect().fill("#3366cc").frame(height: 44).fillWidth() } } }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            canvas.wantsLayer = true
            window.contentView = canvas
            window.orderFrontRegardless()
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: canvas.bounds)
            view.structuralAnimation = 0.2
            canvas.addSubview(view)
            func rows(_ ids: [Int]) -> Value { .list(ids.map { .record(["id": .int($0)]) }) }
            view.runtime.set("items", rows(Array(0..<15)))
            view.updateNow()
            CATransaction.flush()
            canvas.layer?.speed = 0
            canvas.layer?.timeOffset = 0
            view.runtime.set("items", rows([0, 1, 2, 99] + Array(3..<15)))
            view.updateNow()
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            func count(_ l: CALayer) -> Int { (l.animationKeys()?.isEmpty == false ? 1 : 0) + (l.sublayers ?? []).reduce(0) { $0 + count($1) } }
            animated = count(view.content)
            weakView = view
            weakRuntime = view.runtime
            view.removeFromSuperview()
            window.orderOut(nil)
            window.close()
        }
        drain { weakView == nil && weakRuntime == nil }
        XCTAssertGreaterThan(animated, 3, "the insert left paused row animations behind")
        XCTAssertNil(weakView, "LoomView leaked while its list animations were still running")
        XCTAssertNil(weakRuntime, "LoomRuntime leaked")
    }

    func testAccessibilityElementsAndMotionAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakAccessibility: NSAccessibilityElement?
        weak var weakRenderer: AnyObject?
        weak var weakWindow: NSWindow?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state x = 0
            state a = true
            VStack(spacing: 0) {
                Rect().frame(width: 40, height: 40).offset(x: x).animation(.spring).keyframes(scale: [1, 1.2, 1], duration: 1, repeat: true).onDrag { x = dx }.id("knob")
                if a { Rect().frame(width: 10, height: 10).matched("m") } else { Rect().frame(width: 20, height: 20).matched("m") }
                Button("Go") { withAnimation(0.3) { a.toggle() } }
            }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            weakAccessibility = view.accessibilityChildren()?.first as? NSAccessibilityElement
            view.gestureMouseDown(CGPoint(x: 150, y: 20))
            _ = view.gestureMouseDragged(CGPoint(x: 190, y: 20))
            _ = view.gestureMouseUp(CGPoint(x: 190, y: 20))
            view.runtime.set("a", .bool(false))
            view.updateNow()
            weakRenderer = view.renderer
            weakWindow = window
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakAccessibility == nil && weakRenderer == nil && weakWindow == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakAccessibility, "accessibility element leaked")
        XCTAssertNil(weakRenderer, "renderer leaked")
        XCTAssertNil(weakWindow, "window leaked")
    }

    func testEditorIsFreedWithItsWindow() {
        weak var weakEditor: LoomEditorView?
        weak var weakPreview: LoomView?
        weak var weakIndex: LoomCompletionIndex?
        autoreleasepool {
            let config = LoomEditorConfiguration(title: "t", source: source, context: LoomUIContext(theme: .light, localize: { $0 }), completion: LoomCompletionData(colorTokens: ["accent"]), save: { _ in })
            let editor = LoomEditorView(config)
            let window = NSWindow(contentRect: editor.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = editor
            editor.type(".col")
            editor.setInspecting(true)
            editor.select(NSRange(location: 40, length: 0))
            _ = LoomCompletion.complete("Tex", cursor: 3, data: config.completion)
            weakIndex = LoomCompletionIndex.cachedIndex
            XCTAssertNotNil(weakIndex)
            weakEditor = editor
            weakPreview = editor.preview
            window.contentView = nil
            window.close()
        }
        drain { weakEditor == nil && weakPreview == nil && weakIndex == nil && LoomCompletionIndex.cachedIndex == nil }
        XCTAssertNil(weakEditor, "LoomEditorView leaked")
        XCTAssertNil(weakPreview, "editor preview leaked")
        XCTAssertNil(weakIndex, "completion index survived the last editor")
        XCTAssertNil(LoomCompletionIndex.cachedIndex)
    }

    func testAgentRendersLeaveNothingBehind() throws {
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
        XCTAssertNil(weakHost, "agent host leaked")
    }

    func testImageSourceRequestsEndWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakSource: FakeImageSource?
        var source: FakeImageSource? = FakeImageSource()
        source?.synchronous = false
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            ScrollView {
                VStack(spacing: 0) {
                    Image("peer:0").frame(width: 32, height: 32)
                    List(spacing: 0) { for i in range(300) { HStack(spacing: 0) { Image("peer:\\(i)").frame(width: 36, height: 36); Text("row \\(i)") }.frame(height: 50) } }.frame(height: 400)
                }
            }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400), images: source)
            window.contentView = view
            view.updateNow()
            if let scroll = view.firstScroll() { view.scroll(scroll, by: 300) }
            view.updateNow()
            view.theme = .dark
            for load in source?.loads ?? [] { load.update(FakeImageSource.image(load.name), true) }
            XCTAssertGreaterThan(source?.live ?? 0, 1)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && source?.live == 0 && ImageLayer.handoff.isEmpty }
        XCTAssertNil(weakView, "LoomView with an image source leaked")
        XCTAssertEqual(source?.live, 0, "every request ends with its view")
        XCTAssertGreaterThan(source?.cancelled.count ?? 0, 1)
        XCTAssertTrue(ImageLayer.handoff.isEmpty)
        weakSource = source
        source = nil
        XCTAssertNil(weakSource, "the image source leaked")
    }

    func testWallpaperPatternRequestsEndWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakWallpaper: CALayer?
        let source = FakeImageSource()
        source.synchronous = false
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("VStack { Wallpaper(colors: [\"#7FA381\", \"#FFF5C5\", \"#336F55\"], pattern: \"peer:pattern\").frame(width: 100, height: 140).id(\"w\") }", prelude: LoomPrelude.telegram).encoded())
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 200, height: 200), images: source)
            window.contentView = view
            view.updateNow()
            XCTAssertEqual(source.live, 1)
            weakWallpaper = (view.element(id: "w")?.renderObject as? CALayer)?.sublayers?.first(where: { $0 is LoomWallpaperLayer })
            XCTAssertNotNil(weakWallpaper)
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakWallpaper == nil && source.live == 0 }
        source.loads.first?.update(FakeImageSource.image("peer:pattern"), false)
        XCTAssertNil(weakView, "LoomView with a sourced wallpaper pattern leaked")
        XCTAssertNil(weakWallpaper, "the wallpaper layer leaked")
        XCTAssertEqual(source.live, 0, "the pattern request ends with its view")
    }

    func testImageRequestsEndWithTheViewBeforeCoreAnimationCommits() throws {
        weak var weakView: LoomView?
        var layers: [Weak] = []
        let source = FakeImageSource()
        source.synchronous = false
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
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400), images: source)
            view.updateNow()
            XCTAssertGreaterThan(source.live, 2)
            func collect(_ l: CALayer) {
                if l is LoomLayer { layers.append(Weak(l)) }
                l.sublayers?.forEach(collect)
            }
            collect(view.content)
            weakView = view
        }
        XCTAssertNil(weakView, "LoomView with an image source leaked")
        XCTAssertEqual(source.live, 0, "requests end when the view is freed, not at Core Animation's next commit")
        CATransaction.commit()
        XCTAssertGreaterThan(layers.count, 20)
        XCTAssertEqual(layers.filter { $0.value != nil }.count, 0, "the whole layer tree goes at the first commit")
    }

    final class Weak {
        weak var value: CALayer?
        init(_ value: CALayer) { self.value = value }
    }

    func testScrolledViewsAreFreed() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.hostedViewsFollowScroll = true
            window.contentView = view
            view.updateNow()
            if let scroll = view.firstScroll() {
                view.scroll(scroll, by: 300)
                view.scroll(scroll, toOffset: 0, animated: true)
            }
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil }
        XCTAssertNil(weakView, "a scrolled LoomView leaked")
    }

    func testRichTextFieldControlsAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakInput: FakeRichInput?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state text = "a"
            state entities = []
            VStack { TextField("p", text: $text).rich(["entities": entities]).id("r").onChange { entities = newValue.entities } }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            var made: FakeRichInput?
            let view = LoomView(document: doc, context: RichInputRowTests.context { made = $0 }, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            window.contentView = view
            view.updateNow()
            XCTAssertTrue(view.focusField(id: "r"))
            made?.changed(.record(["text": .string("ab"), "entities": .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(1)])])]))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "entities"), .list([.record(["type": .string("bold"), "offset": .int(0), "length": .int(1)])]))
            weakView = view
            weakInput = made
            made = nil
            XCTAssertNotNil(weakInput)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakInput == nil }
        XCTAssertNil(weakView, "LoomView with a rich field leaked")
        XCTAssertNil(weakInput, "the rich field's native control leaked")
    }

    func testRevealAnimationAndFlashAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakFlash: CALayer?
        weak var weakScroll: CALayer?
        try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let doc = try LoomCompiler.compile("ScrollView { VStack(spacing: 0) { for i in range(60) { Text(\"Row \\(i)\").frame(height: 40).fillWidth().id(\"r\\(i)\") } } }")
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            XCTAssertTrue(view.reveal(id: "r40"))
            let scroll = view.firstScroll()?.renderObject as? ScrollLayer
            XCTAssertNotNil(scroll?.content.animationKeys()?.first { $0.hasPrefix(LoomView.revealKey) })
            weakFlash = scroll?.content.sublayers?.first { $0.zPosition == 999 }
            XCTAssertNotNil(weakFlash)
            weakScroll = scroll
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakScroll == nil && weakFlash == nil }
        XCTAssertNil(weakView, "LoomView with a running reveal leaked")
        XCTAssertNil(weakScroll, "the scroll layer with a running reveal leaked")
        XCTAssertNil(weakFlash, "the flash layer leaked")
    }

    func testSurfacesAndSpriteHostsAreFreed() throws {
        weak var weakView: LoomView?
        weak var weakSprite: LoomSpriteView?
        weak var weakSurface: LoomSurface?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("""
            state on = true
            VStack {
                if on { Particles(engine: "spritekit", birthRate: 5, field: "noise").frame(width: 40, height: 40) }
                ZStack { Rect().frame(width: 4, height: 4) }.frame(width: 40, height: 40).replicate(3).particles(birthRate: 2).id("r")
                Rect().frame(width: 40, height: 40).fill("red").mask { Circle().frame(width: 20, height: 20) }
                Scene3D { Rect().frame(width: 10, height: 10).rotation3D(30) }.frame(width: 40, height: 40)
            }
            """)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            weakSprite = view.spriteViews.values.first
            weakSurface = (view.element(id: "r")?.renderObject as? LoomLayer)?.surface
            XCTAssertNotNil(weakSprite)
            XCTAssertNotNil(weakSurface)
            view.runtime.set("on", .bool(false))
            view.updateNow()
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakSprite == nil && weakView == nil && weakSurface == nil }
        XCTAssertNil(weakSprite)
        XCTAssertNil(weakView)
        XCTAssertNil(weakSurface)
    }

    func testWindowMaterialsAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakMaterial: LoomMaterial?
        weak var weakBackdrop: CALayer?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("VStack { ZStack {}.frame(width: 80, height: 40).backdrop(material: \"window\", tint: \"#00000040\").cornerRadius(10).id(\"m\") }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            window.contentView = view
            view.updateNow()
            let material = (view.element(id: "m")?.renderObject as? LoomLayer)?.surface?.material
            XCTAssertNotNil(material?.backdrop)
            weakMaterial = material
            weakBackdrop = material?.backdrop
            weakView = view
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakMaterial == nil && weakBackdrop == nil }
        XCTAssertNil(weakView)
        XCTAssertNil(weakMaterial)
        XCTAssertNil(weakBackdrop)
    }

    func testPendingRevealDoesNotRetainTheView() throws {
        weak var weakView: LoomView?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("state late = false\nScrollView { VStack(spacing: 0) { for i in range(60) { Text(\"Row \\(i)\").frame(height: 40).fillWidth().id(\"r\\(i)\") }; if late { Text(\"Late\").frame(height: 40).id(\"late\") } } }")
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            view.updateNow()
            view.revealWhenReady(id: "never")
            view.revealWhenReady(id: "late")
            view.runtime.set("late", .bool(true))
            view.updateNow()
            XCTAssertTrue(view.pendingRevealScheduled)
            weakView = view
        }
        drain { weakView == nil }
        XCTAssertNil(weakView, "LoomView with a pending reveal leaked")
    }

    func testReorderDragsAreFreedWithTheView() throws {
        let reorderSource = """
        state items = [["id": 1], ["id": 2], ["id": 3]]
        ScrollView { VStack(spacing: 0) { for item in items key item.id { Text("row \\(item.id)").frame(height: 40).fillWidth().onTap { emit("open", item.id) } }.onMove { emit("move", from, to) } }.background(.card).cornerRadius(20).clip() }
        """
        for dropped in [true, false] {
            weak var weakView: LoomView?
            weak var weakLift: NSView?
            weak var weakGap: CALayer?
            try autoreleasepool {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                let view = LoomView(document: try LoomCompiler.compile(reorderSource), context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
                view.onEmit = { _, _ in _ = view.metrics }
                window.contentView = view
                view.updateNow()
                func send(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: view.convert(NSPoint(x: 100, y: y), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                view.mouseDown(with: send(.leftMouseDown, 20))
                view.mouseDragged(with: send(.leftMouseDragged, 50))
                view.mouseDragged(with: send(.leftMouseDragged, 100))
                weakLift = view.subviews.first { $0 is LoomLiftView }
                weakGap = view.renderer.reorderGap
                XCTAssertNotNil(weakLift)
                XCTAssertNotNil(weakGap)
                if dropped {
                    view.mouseUp(with: send(.leftMouseUp, 100))
                    drain { view.reorder == nil }
                    XCTAssertNil(view.reorder)
                }
                view.onEmit = nil
                weakView = view
                window.contentView = nil
                window.close()
            }
            drain { weakView == nil && weakLift == nil && weakGap == nil }
            XCTAssertNil(weakView, "LoomView leaked after a \(dropped ? "dropped" : "cancelled") reorder")
            XCTAssertNil(weakLift, "the lift view leaked")
            XCTAssertNil(weakGap, "the gap layer leaked")
        }
    }



    func testRemovedShadersFreeTheirStateAndStopTicking() throws {
        try XCTSkipUnless(LoomShaders.isAvailable, "no Metal device")
        weak var weakState: LoomShaderState?
        let live = LoomShaders.live
        let doc = try LoomCompiler.compile("state on = true\nVStack { if on { Text(\"a\").shader(\"shimmer\", animated: true); MetalView(\"aurora\").frame(width: 40, height: 40) } }")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        window.contentView = view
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
        XCTAssertNil(weakState, "LoomShaderState leaked")
        XCTAssertEqual(LoomShaders.live, live)
        XCTAssertFalse(LoomShaderTicker.shared.isRunning)
        window.contentView = nil
        window.close()
    }

    func testInteractionProxiesAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakProxy: NSView?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("VStack(spacing: 0) { Rect().frame(width: 40, height: 40).fill(.red).id(\"thumb\") }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            let proxy = view.interactionView(id: "thumb")
            _ = proxy?.copy()
            view.setInteractionHidden(true, id: "thumb")
            weakView = view
            weakProxy = proxy
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakProxy == nil }
        XCTAssertNil(weakView, "LoomView with an interaction proxy leaked")
        XCTAssertNil(weakProxy, "the interaction proxy leaked")
    }

    func testOverlayModalPresentationIsFreedWithItsLastModal() {
        weak var weakPresentation: LoomModalOverlayPresentation?
        weak var weakOverlay: NSWindow?
        weak var weakModal: LoomModalView?
        autoreleasepool {
            let main = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 500, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            main.isReleasedWhenClosed = false
            let child = NSWindow(contentRect: NSRect(x: 150, y: 150, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            child.isReleasedWhenClosed = false
            main.orderFront(nil)
            child.orderFront(nil)
            LoomModalOverlayPresentation.presentationParent = { [weak main, weak child] window in window === child ? main : nil }
            let modal = LoomModalView.present(NSView(), size: NSSize(width: 120, height: 80), for: child, appear: .scaleCenter)
            weakModal = modal
            weakPresentation = modal?.overlayPresentation
            weakOverlay = modal?.overlayPresentation?.window
            modal?.close()
            drain { modal?.superview == nil }
            LoomModalOverlayPresentation.presentationParent = { _ in nil }
            child.close()
            main.close()
        }
        drain { weakModal == nil && weakPresentation == nil && weakOverlay == nil }
        XCTAssertNil(weakModal, "overlay LoomModalView leaked")
        XCTAssertNil(weakPresentation, "LoomModalOverlayPresentation leaked")
        XCTAssertNil(weakOverlay, "overlay window leaked")
    }

    func testModalsAreFreedAfterCloseAndWithTheirWindow() throws {
        weak var weakClosed: LoomModalView?
        weak var weakOpen: LoomModalView?
        weak var weakMorphed: LoomModalView?
        weak var weakPage: LoomView?
        weak var weakWindow: NSWindow?
        let doc = try LoomCompiler.compile(source)
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 400))
            let page = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            page.updateNow()
            let closed = LoomModalView.present(page, size: page.frame.size, in: window.contentView!)
            closed.onBackgroundClick = { [weak closed] in closed?.close() }
            closed.resize(NSSize(width: 320, height: 240))
            let open = LoomModalView.present(NSView(), size: NSSize(width: 200, height: 100), in: window.contentView!, appear: .scaleCenter)
            closed.close()
            let source = NSView(frame: NSRect(x: 10, y: 10, width: 80, height: 30))
            source.wantsLayer = true
            window.contentView!.addSubview(source)
            let morphed = LoomModalView.present(NSView(), size: NSSize(width: 200, height: 100), in: window.contentView!, morphFrom: { [weak source] in source })
            morphed.resize(NSSize(width: 220, height: 120))
            morphed.close()
            weakMorphed = morphed
            weakClosed = closed
            weakOpen = open
            weakPage = page
            weakWindow = window
            drain { closed.superview == nil && morphed.superview == nil }
            window.contentView = nil
            window.close()
        }
        drain { weakClosed == nil && weakOpen == nil && weakMorphed == nil && weakPage == nil && weakWindow == nil }
        XCTAssertNil(weakClosed, "closed LoomModalView leaked")
        XCTAssertNil(weakOpen, "LoomModalView left open leaked with its window")
        XCTAssertNil(weakMorphed, "morphing LoomModalView leaked")
        XCTAssertNil(weakPage, "modal page leaked")
        XCTAssertNil(weakWindow, "window leaked")
    }

    func testTextMenuHooksAndTheirSelectionAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakText: Element?
        var shown: [String] = []
        try autoreleasepool {
            let doc = try LoomCompiler.compile("VStack(spacing: 0) { Text(\"Some words here\").onLink { emit(\"link\", url) }.selectable() }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.textMenu = { view, menu in shown.append(menu.text); _ = view.menuEvent }
            context.copyText = { _ in true }
            let view = LoomView(document: doc, context: context, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
            window.contentView = view
            view.updateNow()
            var text: Element?
            view.runtime.root.forEachDescendant { if $0.kind == .text { text = $0 } }
            let rect = try XCTUnwrap(text.flatMap { view.renderer.layerFrameInRoot($0) })
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: view.convert(NSPoint(x: rect.minX + 2, y: rect.midY), to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            view.rightMouseDown(with: event)
            view.copy(nil)
            weakView = view
            weakText = text
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakText == nil }
        XCTAssertEqual(shown, ["Some"])
        XCTAssertNil(weakView, "LoomView with text menu hooks leaked")
        XCTAssertNil(weakText, "the selected text element leaked")
    }

    func testSearchFieldsAreFreedWithTheirInputAndWindow() {
        weak var weakIdle: LoomSearchView?
        weak var weakFocused: LoomSearchView?
        weak var weakInput: NSTextView?
        weak var weakWindow: NSWindow?
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 100))
            let image = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
            let style = LoomSearchView.Style(background: CGColor(gray: 0.9, alpha: 1), searchImage: image, clearImage: image, placeholder: "Search", textColor: .black, placeholderColor: .gray)
            let idle = LoomSearchView(frame: NSRect(x: 10, y: 10, width: 300, height: 30), style: style)
            let focused = LoomSearchView(frame: NSRect(x: 10, y: 50, width: 300, height: 30), style: style)
            window.contentView!.addSubview(idle)
            window.contentView!.addSubview(focused)
            focused.onText = { [weak focused] _ in _ = focused }
            focused.change(state: .focus, animated: true)
            focused.setString("query")
            focused.cancel(true)
            weakInput = focused.input
            weakIdle = idle
            weakFocused = focused
            weakWindow = window
            drainMainQueue()
            window.contentView = nil
            window.close()
        }
        drain { weakIdle == nil && weakFocused == nil && weakInput == nil && weakWindow == nil }
        XCTAssertNil(weakIdle, "idle LoomSearchView leaked")
        XCTAssertNil(weakFocused, "focused LoomSearchView leaked")
        XCTAssertNil(weakInput, "search input leaked")
        XCTAssertNil(weakWindow, "window leaked")
    }

    func testTokenizedViewsAreFreedWithTheirInputAndWindow() {
        weak var weakView: LoomTokenizedView?
        weak var weakInput: NSTextView?
        weak var weakWindow: NSWindow?
        autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            let image = CGContext(data: nil, width: 26, height: 26, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
            let style = LoomTokenizedView.Style(background: .white, grayBackground: .lightGray, textColor: .black, grayTextColor: .gray, underSelectColor: .white, accentColor: .blue, accentSelectColor: .systemBlue, redColor: .red, clearImage: image, placeholder: "Search")
            let view = LoomTokenizedView(frame: NSRect(x: 10, y: 10, width: 340, height: 30), style: style)
            window.contentView!.addSubview(view)
            view.onTokens = { [weak view] _ in _ = view }
            view.onText = { [weak view] _ in _ = view }
            view.onHeight = { [weak view] _, _ in _ = view }
            view.addTokens((0..<20).map { LoomInputToken(id: Int64($0), title: "Peer \($0)") }, animated: true)
            view.addTooltip(for: 3, text: "Can't be added")
            view.markAsFailed([3], animated: true)
            window.makeFirstResponder(view.responder)
            view.setString("query")
            view.perform(command: #selector(NSResponder.deleteBackward(_:)))
            view.removeTokens([1, 2], animated: true)
            weakView = view
            weakInput = view.input
            weakWindow = window
            drainMainQueue()
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakInput == nil && weakWindow == nil }
        XCTAssertNil(weakView, "LoomTokenizedView leaked")
        XCTAssertNil(weakInput, "tokenized input leaked")
        XCTAssertNil(weakWindow, "window leaked")
    }

    func testInlineMediaInTextIsFreedWithTheView() throws {
        let images = LeakInlineSource()
        weak var weakView: LoomView?
        weak var weakMedia: LeakInlineMedia?
        try autoreleasepool {
            let doc = try LoomCompiler.compile("VStack { Text { Span(\"a \"); Span(\"🤡\").emoji(\"lottie:x\") } }")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: doc, context: LoomUIContext(theme: .light, localize: { $0 }), frame: NSRect(x: 0, y: 0, width: 300, height: 100), images: images)
            window.contentView = view
            view.updateNow()
            view.renderer.updateInlinePlayback(visible: view.bounds)
            weakView = view
            weakMedia = images.media
            XCTAssertNotNil(weakMedia)
            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakMedia == nil }
        XCTAssertNil(weakView, "LoomView leaked")
        XCTAssertNil(weakMedia, "inline media leaked")
    }

    func testMenuPresentersPanelsAndWindowsAreFreedAfterClose() throws {
        let doc = try Document(data: LoomCompiler.compile("state items = []\nstate selected = -1\nMenu(items: items, selected: selected)", prelude: LoomPrelude.telegram).encoded())
        weak var weakPresenter: LoomMenuPresenter?
        weak var weakPanel: LoomMenuPanel?
        weak var weakWindow: NSWindow?
        weak var weakContent: LoomView?
        autoreleasepool {
            let host = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            let anchor = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
            host.contentView = anchor
            let item = Value.record(LoomRecord(["title": .string("Reply")]))
            let menu = LoomMenuPresenter(entries: [LoomMenuEntry(title: "Reply", data: item)], style: .init(backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1))) { items in
                LoomView(document: doc, initialState: ["items": items])
            }
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            menu.show(event: event, from: anchor)
            weakPresenter = menu
            weakPanel = menu.levels.first?.surface.panel
            weakWindow = menu.levels.first?.window
            weakContent = menu.levels.first?.content
            XCTAssertNotNil(weakPanel)
            menu.close()
            host.close()
        }
        drain { weakPresenter == nil && weakPanel == nil && weakWindow == nil && weakContent == nil }
        XCTAssertNil(weakPresenter, "menu presenter leaked")
        XCTAssertNil(weakPanel, "menu panel leaked")
        XCTAssertNil(weakWindow, "menu window leaked")
        XCTAssertNil(weakContent, "menu content leaked")
    }

    private func mallocBlocks() -> Int {
        var s = malloc_statistics_t()
        malloc_zone_statistics(nil, &s)
        return Int(s.blocks_in_use)
    }

    private func tickView(_ source: String) throws -> (LoomView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 400), trust: .app)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    func testHandleLoopWithoutARunLoopKeepsMallocBlocksBounded() throws {
        let (view, window) = try tickView("state n = 0\non tick(dt) { n += 1 }\nText(\"hello\")")
        for _ in 0..<200 { autoreleasepool { _ = view.handle("tick", [.double(0.008)]) } }
        let before = mallocBlocks()
        for _ in 0..<3000 { autoreleasepool { _ = view.handle("tick", [.double(0.008)]) } }
        let grown = mallocBlocks() - before
        XCTAssertEqual(view.runtime.value(of: "n"), .int(3200))
        XCTAssertLessThan(grown, 600, "LoomView.handle left \(grown) malloc blocks behind over 3000 calls")
        window.contentView = nil
        window.close()
        drainMainQueue()
    }

    static let textSource = "state n = 0\non tick(dt) { n += 1 }\nVStack { Text(\"\\(n % 40)\"); HStack { Text(\"row\"); Text(\"\\(n % 7) of 7\").bold() } }"
    static let textWindowTicks = 1000
    static let textWindowLimit = 200

    private func textUpdateGrowth(warmup: Int, windows: Int, perUpdate: ((LoomView) -> Void)? = nil) throws -> [Int] {
        let (view, window) = try tickView(LeakTests.textSource)
        func run(_ count: Int) {
            for _ in 0..<count {
                autoreleasepool {
                    _ = view.handle("tick", [.double(0.008)])
                    perUpdate?(view)
                    while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {}
                }
            }
        }
        func settle() {
            for _ in 0..<3 {
                autoreleasepool {
                    CATransaction.flush()
                    drainMainQueue()
                    while CFRunLoopRunInMode(.defaultMode, 0, true) == .handledSource {}
                }
            }
        }
        run(warmup)
        settle()
        var samples = [mallocBlocks()]
        for _ in 0..<windows {
            run(LeakTests.textWindowTicks)
            settle()
            samples.append(mallocBlocks())
        }
        window.contentView = nil
        window.close()
        drainMainQueue()
        return zip(samples.dropFirst(), samples).map { $0 - $1 }
    }

    private func steadyGrowth(_ windows: [Int]) -> Int {
        windows.sorted()[windows.count / 4]
    }

    func testChangingTextPlateausAtTheTextCacheLimits() throws {
        let growth = try textUpdateGrowth(warmup: 9000, windows: 7)
        XCTAssertLessThan(steadyGrowth(growth), LeakTests.textWindowLimit, "text updates over bounded values grow in every window: malloc block growth per \(LeakTests.textWindowTicks) updates \(growth)")
    }

    func testTextPlateauCheckCatchesALayoutRetainedPerUpdate() throws {
        var retained: [CTLine] = []
        let growth = try textUpdateGrowth(warmup: 3000, windows: 3) { view in
            let n = view.runtime.value(of: "n")?.asInt ?? 0
            let text = NSAttributedString(string: "\(n % 7) of 7", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])
            retained.append(CTLineCreateWithAttributedString(text))
        }
        XCTAssertEqual(retained.count, 6000)
        XCTAssertGreaterThan(steadyGrowth(growth), LeakTests.textWindowLimit * 5, "a layout retained per update must fail the plateau check: \(growth)")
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

extension LeakTests {
    func testSearchFieldControlIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakSearch: LoomSearchView?
        try autoreleasepool {
            let (w, view) = try SearchFieldTests().make("""
            state q = ""
            SearchField("Find", text: $q).id("q")
            """)
            let s = try XCTUnwrap(SearchFieldTests().search(view))
            s.change(state: .focus, animated: true)
            s.setString("abc")
            view.updateNow()
            weakView = view
            weakSearch = s
            w.makeFirstResponder(nil)
            w.contentView = nil
            w.close()
        }
        drain { weakView == nil && weakSearch == nil }
        XCTAssertNil(weakView)
        XCTAssertNil(weakSearch)
    }

    func testCaptureMaskIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakMask: CALayer?
        try autoreleasepool {
            let t = CaptureProtectionTests()
            let view = try t.makeView("VStack { Rect().frame(width: 40, height: 40).preventsCapture().id(\"r\") }")
            weakMask = try t.waitForMask(try t.layer(view, "r"))
            weakView = view
            XCTAssertNotNil(weakMask)
            t.tearDown()
        }
        drain { weakView == nil && weakMask == nil }
        XCTAssertNil(weakView)
        XCTAssertNil(weakMask)
    }

    func testViewClosedDuringACardFlipIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakHost: CALayer?
        weak var weakOverlay: CALayer?
        try autoreleasepool {
            let t = CaptureProtectionTests()
            let view = try t.makeView("state side = true\nVStack { ZStack { if side { Rect().frame(width: 40, height: 40) } else { Rect().frame(width: 30, height: 30) } }.frame(width: 40, height: 40).contentTransition(\"flip\").id(\"c\") }")
            let host = try t.layer(view, "c")
            view.runtime.set("side", .bool(false))
            view.updateNow()
            XCTAssertNotNil(LoomCardFlip.running(on: host))
            weakOverlay = host.superlayer?.superlayer
            weakHost = host
            weakView = view
            t.tearDown()
        }
        drain { weakView == nil && weakHost == nil && weakOverlay == nil }
        XCTAssertNil(weakView)
        XCTAssertNil(weakHost)
        XCTAssertNil(weakOverlay)
    }

    func testViewAndRuntimeAreFreedWithPendingAwaitsOnCloseAndReload() throws {
        var heldCalls: [LoomCall] = []
        var cancelledCount = 0
        let api = LoomLibrary(name: "api", summary: "Leak test async library.", functions: [
            LoomFunction("wait", [], kind: .async, access: .public, summary: "Holds call."),
        ])
        let libs = LoomLibraries.standard.merged(with: LoomLibraries([api]))
        libs.implementAsync("api.wait") { _, call in
            call.onCancel { cancelledCount += 1 }
            heldCalls.append(call)
        }
        let doc1 = try LoomCompiler.compile("""
        import api
        state value = "init"
        exclusive on start() {
            value = await api.wait()
        }
        Text(value)
        """, libraries: libs, trust: .app)
        let doc2 = try LoomCompiler.compile("""
        import api
        state value = "init"
        exclusive on start() {
            value = await api.wait()
        }
        VStack { Text(value) }
        """, libraries: libs, trust: .app)

        weak var weakView: LoomView?
        weak var weakFirstRuntime: LoomRuntime?
        weak var weakSecondRuntime: LoomRuntime?
        autoreleasepool {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libs
            let view = LoomView(document: doc1, context: context, frame: NSRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            view.updateNow()
            weakView = view
            weakFirstRuntime = view.runtime
            XCTAssertTrue(view.handle("start"))
            XCTAssertEqual(view.runtime.pendingAwaitCount, 1)

            view.update(context: context, document: doc2)
            weakSecondRuntime = view.runtime
            XCTAssertEqual(cancelledCount, 1)
            XCTAssertTrue(heldCalls[0].isCancelled)
            heldCalls[0].reply(.string("stale"))

            XCTAssertTrue(view.handle("start"))
            XCTAssertEqual(view.runtime.pendingAwaitCount, 1)

            window.contentView = nil
            window.close()
        }
        drain { weakView == nil && weakFirstRuntime == nil && weakSecondRuntime == nil }
        XCTAssertNil(weakView, "LoomView leaked with pending awaits")
        XCTAssertNil(weakFirstRuntime, "Retired LoomRuntime leaked after document reload")
        XCTAssertNil(weakSecondRuntime, "LoomRuntime leaked after window close with pending await")
        XCTAssertEqual(cancelledCount, 2)
        heldCalls.last?.reply(.string("afterClose"))
        drainMainQueue()
    }
}
