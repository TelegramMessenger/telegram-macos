import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

private final class PressBox: LoomNativeControl {
    let view: NSView = {
        let v = NSView()
        v.wantsLayer = true
        return v
    }()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class PressGlass: LoomHostedGlass {
    let view: NSView = {
        let v = NSView()
        v.wantsLayer = true
        return v
    }()
    func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
}

final class StrokeKeyframesTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, media: [String: PressBox] = [:], window: Bool = false, glass: Bool = false) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        var native: LoomUIContext?
        if glass {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.makeGlass = { _ in PressGlass() }
            native = context
        }
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300), native: native)
        view.trust = .app
        if !media.isEmpty { view.media = { e, _ in media[e.style.image] } }
        if window {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
            w.isReleasedWhenClosed = false
            w.contentView = view
            windows.append(w)
        }
        view.updateNow()
        return view
    }

    private func same(_ f: CAMediaTimingFunction?, _ t: LoomTiming) -> Bool {
        guard let f else { return false }
        let g = LoomCurve.timingFunction(t)
        for i in 1...2 {
            var a: [Float] = [0, 0], b: [Float] = [0, 0]
            f.getControlPoint(at: i, values: &a)
            g.getControlPoint(at: i, values: &b)
            if a != b { return false }
        }
        return true
    }

    private func shape(_ view: LoomView, _ id: String) throws -> CAShapeLayer {
        let l = try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
        return try XCTUnwrap(Renderer.strokeShapes(l).first)
    }

    func testTheModelParsesStrokeTracksAndPerTrackCurves() throws {
        let k = try XCTUnwrap(LoomKeyframes.parse(.record([
            "strokeStart": .list([.int(0), .int(1)]), "strokeStartCurve": .string("easeIn"),
            "strokeEnd": .list([.int(0), .int(1)]), "strokeEndCurve": .string("easeOut"),
            "dashPhase": .list([.int(0), .int(8)]), "duration": .double(1.25), "repeat": .bool(true),
        ])))
        XCTAssertEqual(k.values["strokeStart"], [0, 1])
        XCTAssertEqual(k.values["strokeEnd"], [0, 1])
        XCTAssertEqual(k.values["lineDashPhase"], [0, 8])
        XCTAssertEqual(k.trackCurves["strokeStart"], .named("easeIn"))
        XCTAssertEqual(k.trackCurves["strokeEnd"], .named("easeOut"))
        XCTAssertNil(k.trackCurves["lineDashPhase"])
        XCTAssertEqual(k.repeatCount, .infinity)
    }

    func testStrokeTracksAnimateThePathShapeWithTheirOwnCurves() throws {
        let view = try makeView("""
        ZStack {
            Path("M0 0 L10 0 L10 10").frame(width: 40, height: 40).border(.accent, 2).keyframes(strokeStart: [0, 1], strokeStartCurve: "easeIn", strokeEnd: [0, 1], strokeEndCurve: "easeOut", duration: 1.25, repeat: true).id("arc")
        }
        """)
        let s = try shape(view, "arc")
        let start = try XCTUnwrap(s.animation(forKey: "loom.kf.strokeStart") as? CAKeyframeAnimation)
        let end = try XCTUnwrap(s.animation(forKey: "loom.kf.strokeEnd") as? CAKeyframeAnimation)
        XCTAssertEqual(start.keyPath, "strokeStart")
        XCTAssertEqual(end.keyPath, "strokeEnd")
        XCTAssertEqual(start.duration, 1.25, accuracy: 1e-9)
        XCTAssertEqual(start.repeatCount, .infinity)
        XCTAssertTrue(same(start.timingFunctions?.first, .named("easeIn")))
        XCTAssertTrue(same(end.timingFunctions?.first, .named("easeOut")))
    }

    func testDashPhaseTrackAndStaticPhase() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 40, height: 40).cornerRadius(8).border(.accent, 2).dash(["pattern": [4, 2], "phase": 3]).keyframes(dashPhase: [0, 6], duration: 0.5, repeat: true).id("box")
        }
        """)
        let s = try shape(view, "box")
        XCTAssertEqual(s.lineDashPattern, [4, 2])
        XCTAssertEqual(s.lineDashPhase, 3)
        let phase = try XCTUnwrap(s.animation(forKey: "loom.kf.lineDashPhase") as? CAKeyframeAnimation)
        XCTAssertEqual(phase.keyPath, "lineDashPhase")
    }

    func testRemovingTheKeyframesStopsTheStrokeTracks() throws {
        let view = try makeView("""
        state on = true
        ZStack {
            if on { Path("M0 0 L10 0").frame(width: 40, height: 4).border(.accent, 2).keyframes(strokeEnd: [0, 1], duration: 1, repeat: on).id("p") } else { Path("M0 0 L10 0").frame(width: 40, height: 4).border(.accent, 2).id("p") }
        }
        """)
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let s = try shape(view, "p")
        XCTAssertNil(s.animation(forKey: "loom.kf.strokeEnd"))
    }

    func testPerTrackCurveOverridesCurveForOtherTracksToo() throws {
        let view = try makeView("""
        ZStack { Rect().frame(width: 40, height: 4).keyframes(opacity: [0, 1], opacityCurve: "easeOut", x: [0, 10], curve: "linear", duration: 1).id("r") }
        """)
        let l = try XCTUnwrap(view.element(id: "r")?.renderObject as? CALayer)
        let opacity = try XCTUnwrap(l.animation(forKey: "loom.kf.opacity") as? CAKeyframeAnimation)
        let x = try XCTUnwrap(l.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertTrue(same(opacity.timingFunctions?.first, .named("easeOut")))
        XCTAssertTrue(same(x.timingFunctions?.first, .named("linear")))
    }

    func testInactiveWindowsPauseEndlessAnimationsOnly() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("spin")
            Rect().frame(width: 20, height: 20).id("still")
        }
        """, window: true)
        let spin = try XCTUnwrap(view.element(id: "spin")?.renderObject as? CALayer)
        let still = try XCTUnwrap(view.element(id: "still")?.renderObject as? CALayer)
        XCTAssertFalse(view.window?.isKeyWindow ?? true)
        view.pausesWhenInactive = true
        XCTAssertEqual(spin.speed, 0)
        XCTAssertEqual(still.speed, 1)
        view.pausesWhenInactive = false
        XCTAssertEqual(spin.speed, 1)
        XCTAssertTrue(view.inactivePausedLayers.allObjects.isEmpty)
        spin.speed = 0.5
        view.pausesWhenInactive = true
        XCTAssertEqual(spin.speed, 0)
        view.pausesWhenInactive = false
        XCTAssertEqual(spin.speed, 0.5)
    }

    func testInactivePauseCanBeScopedToOneSubtree() throws {
        let view = try makeView("""
        state more = false
        ZStack {
            ZStack {
                Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("typing")
                if more { Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("recording") }
            }.id("activities")
            Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("panel")
        }
        """, window: true)
        let typing = try XCTUnwrap(view.element(id: "typing")?.renderObject as? CALayer)
        let panel = try XCTUnwrap(view.element(id: "panel")?.renderObject as? CALayer)
        view.inactivePauseRootId = "activities"
        view.pausesWhenInactive = true
        XCTAssertEqual(typing.speed, 0)
        XCTAssertEqual(panel.speed, 1)
        view.runtime.set("more", .bool(true))
        view.updateNow()
        let recording = try XCTUnwrap(view.element(id: "recording")?.renderObject as? CALayer)
        XCTAssertEqual(recording.speed, 0)
        view.pausesWhenInactive = false
        XCTAssertEqual(typing.speed, 1)
        XCTAssertEqual(recording.speed, 1)
        XCTAssertEqual(panel.speed, 1)
    }

    func testInactiveWindowsPauseOnlyNewLayersAfterRendersAndResetRecycledOnes() throws {
        let view = try makeView("""
        state more = false
        state spinning = true
        ZStack {
            if spinning { Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("spin") }
            if more { Rect().frame(width: 20, height: 20).keyframes(rotation: [0, 360], duration: 1, repeat: true).id("late") }
        }
        """, window: true)
        view.pausesWhenInactive = true
        let spin = try XCTUnwrap(view.element(id: "spin")?.renderObject as? CALayer)
        XCTAssertEqual(spin.speed, 0)
        view.runtime.set("more", .bool(true))
        view.updateNow()
        let late = try XCTUnwrap(view.element(id: "late")?.renderObject as? CALayer)
        XCTAssertEqual(late.speed, 0)
        XCTAssertTrue(view.inactivePausedLayers.contains(late))
        view.runtime.set("spinning", .bool(false))
        view.updateNow()
        XCTAssertFalse(view.inactivePausedLayers.contains(spin))
        XCTAssertEqual(spin.speed, 1)
        XCTAssertEqual(spin.timeOffset, 0)
    }

    func testInactiveWindowsPauseRowsCreatedByScrolling() throws {
        let view = try makeView("""
        ScrollView {
            List(spacing: 0) {
                for i in range(200) { Rect().frame(height: 40).fillWidth().keyframes(rotation: [0, 360], duration: 1, repeat: true).id("r\\(i)") }
            }
        }
        """, window: true)
        view.pausesWhenInactive = true
        XCTAssertTrue(view.inactivePaused)
        let scroll = try XCTUnwrap(view.firstScroll())
        XCTAssertNil(view.element(id: "r150")?.renderObject)
        view.scroll(scroll, by: 150 * 40)
        let late = try XCTUnwrap(view.element(id: "r150")?.renderObject as? CALayer)
        XCTAssertEqual(late.speed, 0)
        XCTAssertTrue(view.inactivePausedLayers.contains(late))
        XCTAssertTrue(view.renderer.createdSincePause.isEmpty)
    }

    func testHostedMediaFollowTheGlassPressAndSpringBack() throws {
        let box = PressBox()
        let view = try makeView("""
        ZStack {
            ZStack { Media("badge").frame(width: 20, height: 20).id("m") }.frame(width: 120, height: 40).glass(radius: 16, interactive: true).id("pill")
        }
        """, media: ["badge": box], window: true, glass: true)
        let layer = try XCTUnwrap(box.view.layer)
        let rest = box.view.frame
        var pressed = CATransform3DMakeScale(1.1, 0.9, 1)
        pressed.m41 = 4
        XCTAssertTrue(view.pressGlass(id: "pill", transform: pressed, spring: nil))
        XCTAssertEqual(layer.transform.m11, 1.1, accuracy: 1e-9)
        XCTAssertEqual(layer.transform.m22, 0.9, accuracy: 1e-9)
        XCTAssertFalse(view.pressedGlass.isEmpty)
        view.runtime.invalidateAllLayout()
        view.updateNow()
        XCTAssertEqual(box.view.frame, rest, "a pass during the press keeps the unpressed frame")
        XCTAssertEqual(layer.transform.m11, 1.1, accuracy: 1e-9)
        XCTAssertTrue(view.pressGlass(id: "pill", transform: CATransform3DIdentity, spring: LoomSpring.liftOff))
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        XCTAssertNotNil(layer.animation(forKey: LoomGlassTouch.key))
        XCTAssertTrue(view.pressedGlass.isEmpty)
    }
}
