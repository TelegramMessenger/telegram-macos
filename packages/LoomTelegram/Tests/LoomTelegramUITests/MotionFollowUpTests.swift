import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class MotionFollowUpTests: XCTestCase {
    override func tearDown() {
        LoomStandardLibrary.reduceMotionOverride = nil
        super.tearDown()
    }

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

    func testPerAxisScaleGrowsFromTheAnchor() throws {
        let view = try makeView("""
        ZStack { Rect().frame(width: 100, height: 4).anchor(.leading).scale(x: 0.5).id("fill"); Rect().frame(width: 10, height: 10).scale(2).scale(y: 0.25).id("both") }
        """)
        let fill = try XCTUnwrap(layer(view, "fill"))
        XCTAssertEqual(fill.transform.m11, 0.5)
        XCTAssertEqual(fill.transform.m22, 1)
        XCTAssertEqual(fill.anchorPoint, CGPoint(x: 0, y: 0.5))
        XCTAssertEqual(fill.frame.minX, fill.position.x)
        let both = try XCTUnwrap(layer(view, "both"))
        XCTAssertEqual(both.transform.m11, 2)
        XCTAssertEqual(both.transform.m22, 0.5)
    }

    func testOneAxisChangeSpringsTheScalarAndColourHasItsOwnCurve() throws {
        let view = try makeView("""
        state level = 0
        state previous = 0
        ZStack {
            Rect().frame(width: 100, height: 4).anchor(.leading).scale(x: level > 0 ? 1 : 0).background(level > 0 ? "red" : "secondary")
                .animation(stiffness: 260, damping: level > 0 ? 28 : 34, delay: (level - previous) * 0.06).colorAnimation(duration: 0.25, curve: "easeOut").id("fill")
        }
        """)
        let l = try XCTUnwrap(layer(view, "fill"))
        XCTAssertNil(l.animation(forKey: "transform"))
        view.runtime.set("level", .int(2))
        view.updateNow()
        let group = try XCTUnwrap(l.animation(forKey: "transform") as? CAAnimationGroup)
        XCTAssertEqual(group.beginTime, 0, "a delay counts from the commit")
        let spring = try XCTUnwrap(group.animations?.first as? CASpringAnimation)
        XCTAssertEqual(group.duration, 0.12 + spring.duration, accuracy: 1e-9)
        XCTAssertEqual(spring.keyPath, "transform.scale.x")
        XCTAssertEqual((spring.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual(spring.stiffness, 260)
        XCTAssertEqual(spring.damping, 28)
        XCTAssertEqual(spring.beginTime, 0.12, accuracy: 1e-9)
        XCTAssertEqual(spring.fillMode, .backwards)
        let colour = try XCTUnwrap(l.animation(forKey: "backgroundColor") as? CABasicAnimation)
        XCTAssertFalse(colour is CASpringAnimation)
        XCTAssertEqual(colour.duration, 0.25)
        XCTAssertEqual(colour.timingFunction, CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(colour.beginTime, 0)
        XCTAssertEqual(l.transform.m11, 1)
    }

    func testColourCurveAloneLeavesGeometryStill() throws {
        let view = try makeView("""
        state on = false
        ZStack { Rect().frame(width: on ? 80 : 40, height: 40).background(on ? "red" : "accent").colorAnimation(.easeOut).id("box") }
        """)
        let l = try XCTUnwrap(layer(view, "box"))
        view.runtime.set("on", .bool(true))
        view.updateNow()
        XCTAssertNotNil(l.animation(forKey: "backgroundColor"))
        XCTAssertNil(l.animation(forKey: "bounds"))
        XCTAssertNil(l.animation(forKey: "position"))
    }

    func testTextPushesInWhenItChanges() throws {
        TextRasterizer.shared.asyncEnabled = true
        let view = try makeView("""
        state title = "Weak"
        ZStack { Text(title).contentTransition("push").id("t"); Text(title).contentTransition("fade").id("f"); Text(title).id("plain") }
        """)
        let t = try XCTUnwrap(layer(view, "t"))
        XCTAssertNil(t.animation(forKey: kCATransition))
        view.runtime.set("title", .string("Weak"))
        view.updateNow()
        XCTAssertNil(t.animation(forKey: kCATransition))
        view.runtime.set("title", .string("Strong"))
        view.updateNow()
        let push = try XCTUnwrap(t.animation(forKey: kCATransition) as? CATransition)
        XCTAssertEqual(push.type, .push)
        XCTAssertEqual(push.subtype, .fromTop)
        XCTAssertEqual(push.duration, 0.22)
        XCTAssertNotNil(t.contents ?? t.sublayers?.first { $0 is LiveTextLayer })
        XCTAssertEqual((layer(view, "f")?.animation(forKey: kCATransition) as? CATransition)?.type, .fade)
        XCTAssertNil(layer(view, "plain")?.animation(forKey: kCATransition))
        view.runtime.set("title", .string(""))
        view.updateNow()
        XCTAssertEqual((t.animation(forKey: kCATransition) as? CATransition)?.type, .push)
        XCTAssertEqual(t.bounds.height, 0, "an emptied label has no height, so the push holds and fades the old text")
        t.removeAllAnimations()
        view.runtime.set("title", .string("Weak"))
        view.updateNow()
        XCTAssertEqual((t.animation(forKey: kCATransition) as? CATransition)?.type, .push)
    }

    func testReduceMotionSource() throws {
        LoomStandardLibrary.reduceMotionOverride = true
        let view = try makeView("""
        import motion
        state reduce = false from motion.reduced()
        ZStack { Text(reduce ? "fade" : "push").id("t") }
        """)
        XCTAssertEqual(view.runtime.value(of: "reduce"), .bool(true))
    }

    func testShadowOpacityKeyframes() throws {
        let view = try makeView("""
        ZStack { Rect().frame(width: 40, height: 4).keyframes(shadowOpacity: [0, 0.7, 0], times: [0, 0.35, 1], duration: 0.7).id("glow") }
        """)
        let a = try XCTUnwrap(layer(view, "glow")?.animation(forKey: "loom.kf.shadowOpacity") as? CAKeyframeAnimation)
        XCTAssertEqual(a.keyPath, "shadowOpacity")
        XCTAssertEqual(a.values?.count, 3)
    }

    func testDelayedKeyframesStartAfterTheCommit() throws {
        let view = try makeView("""
        ZStack { Rect().frame(width: 40, height: 4).keyframes(shadowOpacity: [0, 0.7, 0], times: [0, 0.35, 1], duration: 0.7, delay: 0.12).id("glow") }
        """)
        let group = try XCTUnwrap(layer(view, "glow")?.animation(forKey: "loom.kf.shadowOpacity") as? CAAnimationGroup)
        XCTAssertEqual(group.beginTime, 0)
        XCTAssertEqual(group.duration, 0.82, accuracy: 1e-9)
        let a = try XCTUnwrap(group.animations?.first as? CAKeyframeAnimation)
        XCTAssertEqual(a.beginTime, 0.12, accuracy: 1e-9)
        XCTAssertEqual(a.fillMode, .backwards)
    }

    func testShadowPathCanBeTurnedOff() throws {
        let view = try makeView("""
        ZStack { Rect().frame(width: 40, height: 4).cornerRadius(2).shadow(color: "red", radius: 4, x: 0, y: 0, opacity: 0).id("glow"); Rect().frame(width: 40, height: 4).cornerRadius(2).shadow(color: "red", radius: 4, x: 0, y: 0, opacity: 0, path: false).id("content") }
        """)
        XCTAssertNotNil(layer(view, "glow")?.shadowPath)
        let content = try XCTUnwrap(layer(view, "content"))
        XCTAssertNil(content.shadowPath)
        XCTAssertEqual(content.shadowRadius, 4)
    }
}
