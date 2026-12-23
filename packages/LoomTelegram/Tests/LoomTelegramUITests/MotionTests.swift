import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MotionTests: XCTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) -> CALayer? { view.element(id: id)?.renderObject as? CALayer }

    func testCurvesSpringsBeziersAndTimedAnimations() throws {
        XCTAssertEqual(LoomCurve.parse(0.3).0, 0.3)
        XCTAssertNil(LoomCurve.parse(0.3).1)
        guard case let .spring(mass, stiffness, damping, springDuration)? = LoomCurve.parse(.record(["spring": 0.4, "bounce": 0.2])).1?.kind else { return XCTFail() }
        XCTAssertTrue(springDuration == 0 && mass == 1)
        XCTAssertEqual(stiffness, pow(2 * .pi / 0.4, 2), accuracy: 0.001)
        XCTAssertEqual(damping, 2 * 0.8 * (2 * .pi / 0.4), accuracy: 0.001)
        XCTAssertEqual(LoomCurve.parse("easeOut").1?.kind, .timing("easeOut"))
        let timed = LoomCurve.parse(.record(["duration": 0.5, "curve": "linear", "delay": 0.1]))
        XCTAssertTrue(timed.0 == 0.5 && timed.1?.delay == 0.1)

        let (dur, phys) = LoomCurve.parse(.record(["mass": 3, "stiffness": 1000, "damping": 500, "springDuration": 0.5, "duration": 0.2, "delay": 0.1]))
        XCTAssertEqual(dur, 0.2)
        let grp = try XCTUnwrap(phys?.animation(keyPath: "position", from: NSValue(point: .zero)) as? CAAnimationGroup)
        let dSpring = try XCTUnwrap(grp.animations?.first as? CASpringAnimation)
        XCTAssertEqual(grp.duration, 0.3, accuracy: 0.00001)
        XCTAssertEqual(dSpring.beginTime, 0.1, accuracy: 0.00001)
        XCTAssertTrue(dSpring.duration == 0.5 && dSpring.speed == 2.5 && dSpring.fillMode == .backwards)
        let zero = LoomCurve.parse(.record(["stiffness": 1000, "springDuration": 0.5, "duration": 0]))
        XCTAssertTrue(zero.0 == 0 && zero.1 == nil)

        let view = try makeView("""
        state on = true
        state wide = false
        VStack {
            Rect().frame(width: 40, height: 40).opacity(on ? 1 : 0.5).animation(spring: 0.4, bounce: 0.2).id("s")
            Rect().frame(width: wide ? 80 : 40, height: 40).animation(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5, duration: 0.2).id("p")
            Rect().frame(width: wide ? 80 : 40, height: 40).animation(.easeOut).id("e")
            Rect().frame(width: wide ? 80 : 40, height: 40).animation(duration: 0.4, curve: cubicBezier(0.2, 0, 0, 1)).id("b")
            Rect().frame(width: 30, height: 30).keyframes(x: [0, 100, 60], curves: ["easeOut", cubicBezier(0.3, 1.4, 0.6, 1)], duration: 1).id("k")
            Rect().frame(width: 30, height: 30).keyframes(y: [0, 10], curve: "cubic-bezier(0.1, 0.2, 0.3, 0.4)", duration: 1).id("css")
        }
        """)
        let sl = try XCTUnwrap(layer(view, "s"))
        XCTAssertNil(sl.animation(forKey: "opacity"))
        view.runtime.set("on", .bool(false)); view.runtime.set("wide", .bool(true)); view.updateNow()
        XCTAssertEqual(try XCTUnwrap(sl.animation(forKey: "opacity") as? CASpringAnimation).stiffness, CGFloat(pow(2 * .pi / 0.4, 2)), accuracy: 0.01)
        let ps = try XCTUnwrap(layer(view, "p")?.animation(forKey: "bounds") as? CASpringAnimation)
        XCTAssertTrue(ps.mass == 3 && ps.stiffness == 1000 && ps.damping == 500 && ps.duration == 0.5 && ps.speed == 2.5)
        let ea = try XCTUnwrap(layer(view, "e")?.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertTrue(!(ea is CASpringAnimation) && ea.duration == 0.25 && ea.timingFunction == CAMediaTimingFunction(name: .easeOut))
        var pt: [Float] = [0, 0]
        try XCTUnwrap(layer(view, "b")?.animation(forKey: "bounds") as? CABasicAnimation).timingFunction?.getControlPoint(at: 1, values: &pt)
        XCTAssertEqual(pt, [0.2, 0])
        let k = try XCTUnwrap(layer(view, "k")?.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        k.timingFunctions?[1].getControlPoint(at: 1, values: &pt)
        XCTAssertEqual(pt, [0.3, 1.4])
        try XCTUnwrap(layer(view, "css")?.animation(forKey: "loom.kf.y") as? CAKeyframeAnimation).timingFunctions?.first?.getControlPoint(at: 2, values: &pt)
        XCTAssertEqual(pt, [0.3, 0.4])
        XCTAssertEqual(LoomCurve.parse(.list([0.1, 0.2, 0.3, 0.4])).1?.kind, .bezier(0.1, 0.2, 0.3, 0.4))
        XCTAssertNil(LoomTiming.parse(.string("cubicBezier(1, 2)")))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().keyframes(x: [0, 1], curve: cubicBezier(1, 2))"))
    }

    func testKeyframesMatchedGeometryDragAndRestart() throws {
        let kf = try makeView("""
        state pulse = true
        state big = 1.2
        state run = 0
        state other = 0
        VStack {
            Rect().frame(width: 40, height: 40).keyframes(scale: pulse ? [1, big, 1] : [], opacity: [1, 0.5], duration: 0.6, repeat: pulse).id("box")
            Rect().frame(width: 40, height: 40).opacity(other > 0 ? 0.9 : 1).keyframes(width: [0, 40], duration: 1, restart: run).id("r")
            ZStack(alignment: .leading) { Rect().frame(width: 100, height: 8).fill(.accent).keyframes(width: [0, 100], height: [4, 8], background: ["#ff0000", "#00ff00"], scaleX: [1, 2], scaleY: [1, 0.5], duration: 1).id("bar") }
            Rect().frame(width: 100, height: 8).anchor(.trailing).keyframes(width: [0, 100], duration: 1).id("a")
            Circle().frame(width: 20, height: 20).keyframes(foreground: [.accent, "#000000"], duration: 1).id("c")
            Path("M0 0 L10 0 L5 8 Z").frame(width: 20, height: 16).fill(.accent).keyframes(color: ["#ff0000", "#0000ff"], duration: 1).id("p")
        }
        """)
        let box = try XCTUnwrap(layer(kf, "box"))
        let scale = try XCTUnwrap(box.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)
        XCTAssertTrue(scale.keyPath == "transform.scale" && scale.repeatCount == .infinity)
        kf.runtime.set("big", .double(1.5)); kf.updateNow()
        XCTAssertEqual((box.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)?.values as? [NSNumber], [1, 1.5, 1])
        kf.runtime.set("pulse", .bool(false)); kf.updateNow()
        XCTAssertTrue(box.animation(forKey: "loom.kf.scale") == nil && box.animation(forKey: "loom.kf.opacity")?.repeatCount == 0)

        let rl = try XCTUnwrap(layer(kf, "r")), firstR = try XCTUnwrap(rl.animation(forKey: "loom.kf.width"))
        kf.runtime.set("other", .int(1)); kf.updateNow()
        XCTAssertTrue(rl.animation(forKey: "loom.kf.width") === firstR)
        kf.runtime.set("run", .int(1)); kf.updateNow()
        XCTAssertTrue(layer(kf, "r") === rl && rl.animation(forKey: "loom.kf.width") !== firstR)

        let bar = try XCTUnwrap(layer(kf, "bar"))
        let edge = try XCTUnwrap(bar.animation(forKey: "loom.kf.width.edge") as? CAKeyframeAnimation)
        XCTAssertTrue(edge.isAdditive && (edge.values as? [NSNumber]) == [-50, 0])
        XCTAssertEqual((bar.animation(forKey: "loom.kf.scaleX") as? CAKeyframeAnimation)?.keyPath, "transform.scale.x")
        XCTAssertNil(layer(kf, "a")?.animation(forKey: "loom.kf.width.edge"))
        XCTAssertEqual((layer(kf, "c")?.animation(forKey: "loom.kf.foreground") as? CAKeyframeAnimation)?.keyPath, "backgroundColor")
        XCTAssertEqual((try XCTUnwrap(layer(kf, "p")?.sublayers?.first { $0 is CAShapeLayer }).animation(forKey: "loom.kf.foreground") as? CAKeyframeAnimation)?.keyPath, "fillColor")

        let mg = try makeView("""
        state a = true
        VStack(spacing: 0, alignment: .leading) {
            Button("go") { withAnimation(0.3) { a.toggle() } }.id("go")
            if a { Rect().frame(width: 20, height: 20).matched("m").id("small") } else { Rect().frame(width: 80, height: 40).padding(leading: 100).matched("m").id("large") }
        }
        """)
        let small = try XCTUnwrap(layer(mg, "small"))
        mg.activate(try XCTUnwrap(mg.element(id: "go"))); mg.updateNow()
        let large = try XCTUnwrap(layer(mg, "large"))
        XCTAssertEqual((try XCTUnwrap(large.animation(forKey: "loom.matched.position") as? CABasicAnimation).fromValue as? NSValue)?.pointValue, CGPoint(x: small.frame.midX, y: small.frame.midY))
        XCTAssertTrue(small.isHidden && large.animation(forKey: "appear") == nil)

        let drag = try makeView("state x = 0\nZStack(alignment: .topLeading) { Rect().frame(width: 50, height: 50).offset(x: x).animation(.spring).onDrag { if ended { x = 0 } else { x = dx } }.id(\"knob\") }")
        let knob = try XCTUnwrap(layer(drag, "knob"))
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: drag.convert(CGPoint(x: x, y: 25), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: drag.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        drag.mouseDown(with: try mouse(.leftMouseDown, 25))
        drag.mouseDragged(with: try mouse(.leftMouseDragged, 26))
        XCTAssertEqual(knob.transform.m41, 0)
        drag.mouseDragged(with: try mouse(.leftMouseDragged, 65))
        XCTAssertTrue(knob.animation(forKey: "transform") == nil && knob.transform.m41 == 40)
        drag.mouseUp(with: try mouse(.leftMouseUp, 70))
        drag.updateNow()
        XCTAssertTrue(drag.runtime.value(of: "x")?.asDouble == 0 && knob.animation(forKey: "transform") is CASpringAnimation)
    }

    func testFrameClockVisibilityRateCapAndRelease() throws {
        weak var weakClock: LoomFrameClock?, weakView: LoomView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("import time\nstate ms = 0 from time.frame()\nText(\"\\(ms)\")", libraries: .standard, trust: .untrusted).encoded())
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            view.updateNow()
            let clock = try XCTUnwrap(view.frameClock)
            weakClock = clock; weakView = view
            XCTAssertTrue(clock.subscriberCount == 1 && !view.frameClockRunning)
            let w = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = view
            XCTAssertEqual(view.frameClockRunning, clock.isVisible)
            view.isHidden = true; XCTAssertFalse(view.frameClockRunning)
            view.isHidden = false; w.contentView = nil; w.close()
            XCTAssertFalse(view.frameClockRunning)
        }
        XCTAssertNil(weakView); XCTAssertNil(weakClock)

        let capDoc = try Document(data: LoomCompiler.compile("import time\nstate ms = 0 from time.frame(20)\nText(\"\\(ms)\")", libraries: .standard, trust: .untrusted).encoded())
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let view = LoomView(document: capDoc, frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.trust = .untrusted
        w.contentView = view
        let cancel = view.loomFrames(maxFps: 0) { _ in }
        XCTAssertEqual(view.frameClock?.subscriberCount, 2)
        cancel()
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        let clock = try XCTUnwrap(view.frameClock)
        clock.visibilityOverride = true; clock.refresh()
        XCTAssertTrue(view.frameClockRunning)
        for t in [10.0, 10.016, 10.033, 10.050, 10.100] { clock.deliver(t) }
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "ms"), .int(100))
        clock.visibilityOverride = false; clock.refresh()
        XCTAssertFalse(view.frameClockRunning)
        let drained = expectation(description: "drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(view.runtime.value(of: "ms")?.asInt, 100)
        w.contentView = nil; w.close()
    }
}
