import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MotionTests: XCTestCase {
    func makeView(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        view.updateNow()
        return view
    }

    func layer(_ view: LoomView, _ id: String) -> CALayer? {
        view.element(id: id)?.renderObject as? CALayer
    }

    func testCurvesParse() {
        XCTAssertEqual(LoomCurve.parse(0.3).0, 0.3)
        XCTAssertNil(LoomCurve.parse(0.3).1)
        guard case let .spring(mass, stiffness, damping, springDuration)? = LoomCurve.parse(.record(["spring": 0.4, "bounce": 0.2])).1?.kind else { return XCTFail() }
        XCTAssertEqual(springDuration, 0)
        XCTAssertEqual(mass, 1)
        XCTAssertEqual(stiffness, pow(2 * .pi / 0.4, 2), accuracy: 0.001)
        XCTAssertEqual(damping, 2 * 0.8 * (2 * .pi / 0.4), accuracy: 0.001)
        XCTAssertEqual(LoomCurve.parse("easeOut").1?.kind, .timing("easeOut"))
        let timed = LoomCurve.parse(.record(["duration": 0.5, "curve": "linear", "delay": 0.1]))
        XCTAssertEqual(timed.0, 0.5)
        XCTAssertEqual(timed.1?.delay, 0.1)
    }

    func testSpringCurveAnimatesPropertyChanges() throws {
        let view = try makeView("""
        state on = true
        ZStack { Rect().frame(width: 40, height: 40).opacity(on ? 1 : 0.5).animation(spring: 0.4, bounce: 0.2).id("box") }
        """)
        let l = try XCTUnwrap(layer(view, "box"))
        XCTAssertNil(l.animation(forKey: "opacity"))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: "opacity") as? CASpringAnimation)
        XCTAssertEqual(a.stiffness, CGFloat(pow(2 * .pi / 0.4, 2)), accuracy: 0.01)
        XCTAssertEqual(l.opacity, 0.5)
    }

    func testPhysicalSpringWithExplicitPlaybackMatchesLegacy() throws {
        let view = try makeView("""
        state wide = false
        ZStack {
            Rect().frame(width: wide ? 80 : 40, height: 40)
                .animation(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5, duration: 0.2)
                .id("box")
        }
        """)
        let box = try XCTUnwrap(layer(view, "box"))
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        let spring = try XCTUnwrap(box.animation(forKey: "bounds") as? CASpringAnimation)
        XCTAssertEqual(spring.mass, 3)
        XCTAssertEqual(spring.stiffness, 1000)
        XCTAssertEqual(spring.damping, 500)
        XCTAssertEqual(spring.initialVelocity, 0)
        XCTAssertEqual(spring.duration, 0.5)
        XCTAssertEqual(spring.speed, 2.5)
        XCTAssertEqual(spring.timingFunction, CAMediaTimingFunction(name: .linear))
        XCTAssertEqual(box.bounds.width, 80)
    }

    func testDelayedPhysicalSpringUsesPlaybackDuration() throws {
        let (duration, curve) = LoomCurve.parse(.record([
            "mass": 3, "stiffness": 1000, "damping": 500, "springDuration": 0.5,
            "duration": 0.2, "delay": 0.1,
        ]))
        XCTAssertEqual(duration, 0.2)
        let animation = try XCTUnwrap(curve?.animation(keyPath: "position", from: NSValue(point: .zero)))
        let group = try XCTUnwrap(animation as? CAAnimationGroup)
        let spring = try XCTUnwrap(group.animations?.first as? CASpringAnimation)
        XCTAssertEqual(group.duration, 0.3, accuracy: 0.00001)
        XCTAssertEqual(spring.beginTime, 0.1, accuracy: 0.00001)
        XCTAssertEqual(spring.duration, 0.5)
        XCTAssertEqual(spring.speed, 2.5)
        XCTAssertEqual(spring.fillMode, .backwards)
        let zero = LoomCurve.parse(.record(["stiffness": 1000, "springDuration": 0.5, "duration": 0]))
        XCTAssertEqual(zero.0, 0)
        XCTAssertNil(zero.1)
    }

    func testTimedCurve() throws {
        let view = try makeView("""
        state wide = false
        ZStack { Rect().frame(width: wide ? 80 : 40, height: 40).animation(.easeOut).id("box") }
        """)
        let l = try XCTUnwrap(layer(view, "box"))
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(l.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertFalse(a is CASpringAnimation)
        XCTAssertEqual(a.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(a.duration, 0.25)
    }

    func testKeyframesStartRestartAndStop() throws {
        let view = try makeView("""
        state pulse = true
        state big = 1.2
        ZStack { Rect().frame(width: 40, height: 40).keyframes(scale: pulse ? [1, big, 1] : [], opacity: [1, 0.5], duration: 0.6, repeat: pulse).id("box") }
        """)
        let l = try XCTUnwrap(layer(view, "box"))
        let scale = try XCTUnwrap(l.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)
        XCTAssertEqual(scale.keyPath, "transform.scale")
        XCTAssertEqual(scale.values as? [NSNumber], [1, 1.2, 1])
        XCTAssertEqual(scale.repeatCount, .infinity)
        XCTAssertNotNil(l.animation(forKey: "loom.kf.opacity"))
        view.runtime.set("big", .double(1.5))
        view.updateNow()
        XCTAssertEqual((l.animation(forKey: "loom.kf.scale") as? CAKeyframeAnimation)?.values as? [NSNumber], [1, 1.5, 1])
        view.runtime.set("pulse", .bool(false))
        view.updateNow()
        XCTAssertNil(l.animation(forKey: "loom.kf.scale"))
        XCTAssertEqual(l.animation(forKey: "loom.kf.opacity")?.repeatCount, 0)
    }

    func testMatchedGeometryMovesTheNewViewFromTheOldFrame() throws {
        let view = try makeView("""
        state a = true
        VStack(spacing: 0, alignment: .leading) {
            Button("go") { withAnimation(0.3) { a.toggle() } }.id("go")
            if a { Rect().frame(width: 20, height: 20).matched("m").id("small") } else { Rect().frame(width: 80, height: 40).padding(leading: 100).matched("m").id("large") }
        }
        """)
        let small = try XCTUnwrap(layer(view, "small"))
        view.activate(try XCTUnwrap(view.element(id: "go")))
        view.updateNow()
        let large = try XCTUnwrap(layer(view, "large"))
        let move = try XCTUnwrap(large.animation(forKey: "loom.matched.position") as? CABasicAnimation)
        XCTAssertEqual((move.fromValue as? NSValue)?.pointValue, CGPoint(x: small.frame.midX, y: small.frame.midY))
        XCTAssertEqual((large.animation(forKey: "loom.matched.size") as? CABasicAnimation)?.fromValue as? NSValue, NSValue(size: CGSize(width: 20, height: 20)))
        XCTAssertNil(large.animation(forKey: "appear"))
        XCTAssertTrue(small.isHidden)
    }

    func testDragTracksWithoutAnimationAndSpringsBackOnRelease() throws {
        let view = try makeView("""
        state x = 0
        ZStack(alignment: .topLeading) { Rect().frame(width: 50, height: 50).offset(x: x).animation(.spring).onDrag { if ended { x = 0 } else { x = dx } }.id("knob") }
        """)
        let l = try XCTUnwrap(layer(view, "knob"))
        view.gestureMouseDown(CGPoint(x: 25, y: 25))
        XCTAssertFalse(view.gestureMouseDragged(CGPoint(x: 26, y: 25)))
        XCTAssertTrue(view.gestureMouseDragged(CGPoint(x: 65, y: 25)))
        XCTAssertEqual(view.runtime.value(of: "x"), .double(40))
        XCTAssertNil(l.animation(forKey: "transform"))
        XCTAssertEqual(l.transform.m41, 40)
        XCTAssertTrue(view.gestureMouseUp(CGPoint(x: 70, y: 25)))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "x").flatMap { $0.asDouble }, 0)
        XCTAssertTrue(l.animation(forKey: "transform") is CASpringAnimation)
        XCTAssertFalse(view.gestureMouseUp(CGPoint(x: 70, y: 25)))
    }

    func testSizeColorAndAxisScaleTracks() throws {
        let view = try makeView("""
        ZStack(alignment: .leading) { Rect().frame(width: 100, height: 8).fill(.accent).keyframes(width: [0, 100], height: [4, 8], background: ["#ff0000", "#00ff00"], scaleX: [1, 2], scaleY: [1, 0.5], duration: 1).id("bar") }
        """)
        let l = try XCTUnwrap(layer(view, "bar"))
        let width = try XCTUnwrap(l.animation(forKey: "loom.kf.width") as? CAKeyframeAnimation)
        XCTAssertEqual(width.keyPath, "bounds.size.width")
        XCTAssertEqual(width.values as? [NSNumber], [0, 100])
        let edge = try XCTUnwrap(l.animation(forKey: "loom.kf.width.edge") as? CAKeyframeAnimation)
        XCTAssertEqual(edge.keyPath, "position.x")
        XCTAssertTrue(edge.isAdditive)
        XCTAssertEqual(edge.values as? [NSNumber], [-50, 0], "the leading edge stays put while the width grows")
        XCTAssertEqual((l.animation(forKey: "loom.kf.height") as? CAKeyframeAnimation)?.keyPath, "bounds.size.height")
        XCTAssertEqual((l.animation(forKey: "loom.kf.scaleX") as? CAKeyframeAnimation)?.keyPath, "transform.scale.x")
        XCTAssertEqual((l.animation(forKey: "loom.kf.scaleY") as? CAKeyframeAnimation)?.keyPath, "transform.scale.y")
        let color = try XCTUnwrap(l.animation(forKey: "loom.kf.background") as? CAKeyframeAnimation)
        XCTAssertEqual(color.keyPath, "backgroundColor")
        let first = (color.values?.first as! CGColor).components ?? []
        XCTAssertEqual(first.first ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(l.bounds.width, 100, "the model value stays the layout frame")
    }

    func testAnchoredWidthGrowsAboutTheAnchorAndForegroundFillsShapes() throws {
        let view = try makeView("""
        VStack {
            Rect().frame(width: 100, height: 8).anchor(.trailing).keyframes(width: [0, 100], duration: 1).id("a")
            Circle().frame(width: 20, height: 20).keyframes(foreground: [.accent, "#000000"], duration: 1).id("c")
            Path("M0 0 L10 0 L5 8 Z").frame(width: 20, height: 16).fill(.accent).keyframes(color: ["#ff0000", "#0000ff"], duration: 1).id("p")
        }
        """)
        let a = try XCTUnwrap(layer(view, "a"))
        XCTAssertNotNil(a.animation(forKey: "loom.kf.width"))
        XCTAssertNil(a.animation(forKey: "loom.kf.width.edge"))
        XCTAssertEqual((layer(view, "c")?.animation(forKey: "loom.kf.foreground") as? CAKeyframeAnimation)?.keyPath, "backgroundColor")
        let shape = try XCTUnwrap(layer(view, "p")?.sublayers?.first { $0 is CAShapeLayer })
        XCTAssertEqual((shape.animation(forKey: "loom.kf.foreground") as? CAKeyframeAnimation)?.keyPath, "fillColor")
    }

    func testCubicBezierAndPerKeyframeCurves() throws {
        let view = try makeView("""
        state wide = false
        VStack {
            Rect().frame(width: 30, height: 30).keyframes(x: [0, 100, 60], curves: ["easeOut", cubicBezier(0.3, 1.4, 0.6, 1)], duration: 1).id("k")
            Rect().frame(width: 30, height: 30).keyframes(y: [0, 10], curve: "cubic-bezier(0.1, 0.2, 0.3, 0.4)", duration: 1).id("css")
            Rect().frame(width: wide ? 80 : 40, height: 40).animation(duration: 0.4, curve: cubicBezier(0.2, 0, 0, 1)).id("box")
        }
        """)
        let k = try XCTUnwrap(layer(view, "k")?.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertEqual(k.timingFunctions?.count, 2)
        XCTAssertEqual(k.timingFunctions?.first, CAMediaTimingFunction(name: .easeOut))
        var p: [Float] = [0, 0]
        k.timingFunctions?[1].getControlPoint(at: 1, values: &p)
        XCTAssertEqual(p, [0.3, 1.4])
        let css = try XCTUnwrap(layer(view, "css")?.animation(forKey: "loom.kf.y") as? CAKeyframeAnimation)
        css.timingFunctions?.first?.getControlPoint(at: 2, values: &p)
        XCTAssertEqual(p, [0.3, 0.4])
        view.runtime.set("wide", .bool(true))
        view.updateNow()
        let a = try XCTUnwrap(layer(view, "box")?.animation(forKey: "bounds") as? CABasicAnimation)
        XCTAssertEqual(a.duration, 0.4)
        a.timingFunction?.getControlPoint(at: 1, values: &p)
        XCTAssertEqual(p, [0.2, 0])
        XCTAssertEqual(LoomCurve.parse(.list([0.1, 0.2, 0.3, 0.4])).1?.kind, .bezier(0.1, 0.2, 0.3, 0.4))
        XCTAssertNil(LoomTiming.parse(.string("cubicBezier(1, 2)")))
        XCTAssertThrowsError(try LoomCompiler.compile("Rect().keyframes(x: [0, 1], curve: cubicBezier(1, 2))"))
    }

    func testFrameClockRunsOnlyInAVisibleWindowAndEndsWithTheView() throws {
        weak var weakClock: LoomFrameClock?
        weak var weakView: LoomView?
        try autoreleasepool {
            let doc = try Document(data: LoomCompiler.compile("import time\nstate ms = 0 from time.frame()\nText(\"\\(ms)\")", libraries: .standard, trust: .untrusted).encoded())
            let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 100))
            view.updateNow()
            let clock = try XCTUnwrap(view.frameClock)
            weakClock = clock
            weakView = view
            XCTAssertEqual(clock.subscriberCount, 1)
            XCTAssertFalse(view.frameClockRunning, "no window: no display link")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            XCTAssertEqual(view.frameClockRunning, clock.isVisible)
            view.isHidden = true
            XCTAssertFalse(view.frameClockRunning, "hidden: no display link")
            view.isHidden = false
            window.contentView = nil
            window.close()
            XCTAssertFalse(view.frameClockRunning)
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakClock)
    }

    func testUntrustedFrameRateIsCapped() throws {
        let doc = try Document(data: LoomCompiler.compile("Text(\"x\")").encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.trust = .untrusted
        let cancel = view.loomFrames(maxFps: 0) { _ in }
        XCTAssertEqual(view.frameClock?.subscriberCount, 1)
        cancel()
        XCTAssertEqual(view.frameClock?.subscriberCount, 0)
    }

    func testRestartValueReplaysKeyframesOnTheSameLayer() throws {
        let view = try makeView("""
        state run = 0
        state other = 0
        ZStack { Rect().frame(width: 40, height: 40).opacity(other > 0 ? 0.9 : 1).keyframes(width: [0, 40], duration: 1, restart: run).id("box") }
        """)
        let l = try XCTUnwrap(layer(view, "box"))
        let first = try XCTUnwrap(l.animation(forKey: "loom.kf.width"))
        view.runtime.set("other", .int(1))
        view.updateNow()
        XCTAssertTrue(l.animation(forKey: "loom.kf.width") === first, "an unrelated change keeps the running timeline")
        view.runtime.set("run", .int(1))
        view.updateNow()
        XCTAssertTrue(layer(view, "box") === l)
        XCTAssertFalse(l.animation(forKey: "loom.kf.width") === first, "a new restart value replays it")
    }

    func testFrameClockDeliversCappedFramesWhileVisibleAndStopsWhenNot() throws {
        let doc = try Document(data: LoomCompiler.compile("import time\nstate ms = 0 from time.frame(20)\nText(\"\\(ms)\")", libraries: .standard, trust: .untrusted).encoded())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        window.contentView = view
        let clock = try XCTUnwrap(view.frameClock)
        clock.visibilityOverride = true
        clock.refresh()
        XCTAssertTrue(view.frameClockRunning)
        clock.deliver(10.000)
        clock.deliver(10.016)
        clock.deliver(10.033)
        clock.deliver(10.050)
        clock.deliver(10.100)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "ms"), .int(100), "maxFps 20 skips the frames in between; the first frame after a start counts 0")
        let ms = 100
        clock.visibilityOverride = false
        clock.refresh()
        XCTAssertFalse(view.frameClockRunning, "occluded: the display link is released")
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(view.runtime.value(of: "ms")?.asInt ?? 0, ms)
        window.contentView = nil
        window.close()
    }
}
