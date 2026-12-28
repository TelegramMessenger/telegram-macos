import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomCoreAnimation
@testable import LoomUI
import LoomTelegram

final class VoiceBlobTests: XCTestCase {
    private func voice(_ v: LoomView) throws -> (bands: [(low: Double, high: Double, alpha: Double, circle: Bool, path: Bool, level: Bool, cycle: (start: Double, duration: Double)?)], spring: (start: Double, damping: Double, end: Double)?) {
        var data = try XCTUnwrap(v.rustPage?.observe([.string("voicePlayback"), .string("blob")]))
        func number() throws -> Double { try XCTUnwrap(data.double()) }
        func flag() throws -> Bool { try XCTUnwrap(data.byte()) == 1 }
        let bands = try (0..<XCTUnwrap(data.count())).map { _ in
            try (number(), number(), number(), flag(), flag(), flag(), flag() ? (number(), number()) : nil)
        }
        return try (bands, data.isAtEnd ? nil : (number(), number(), number()))
    }

    private func view(_ source: String) throws -> LoomView { try drawnTestView(source, 200, 200) }
    private let source = """
    state level = 0
    state on = false
    VStack { VoiceBlob(level: level, max: 0.3, animated: on).frame(width: 48, height: 48).color("#ff0000").id("blob") }
    """

    func testVoiceBlobBuildsThreeShapesWithLegacyColoursAndScales() throws {
        let v = try view(source)
        let bands = try voice(v).bands
        XCTAssertEqual(bands.count, 3)
        XCTAssertEqual(bands[2].circle, true)
        XCTAssertEqual(bands[1].low, 0.7)
        XCTAssertEqual(bands[0].high, 0.9)
        XCTAssertEqual(bands[2].alpha, 1)
        XCTAssertEqual(bands[1].alpha, 0.3, accuracy: 0.001)
        XCTAssertEqual(bands[0].alpha, 0.15, accuracy: 0.001)
        XCTAssertFalse(bands[0].path)
        XCTAssertNil(bands[0].cycle)
    }

    func testStartMorphsWithOneKeyframeAnimationPerCycleAndStopFreezesTheShape() throws {
        let v = try view(source)
        let window = makeTestWindow(showing: v)
        defer { closeTestWindow(window, detach: true) }
        let page = try XCTUnwrap(v.rustPage), start = Date().timeIntervalSince1970
        page.clock = { start }
        v.runtime.set("level", .double(0.15))
        v.setAndUpdate("on", .bool(true))
        let initial = try voice(v)
        XCTAssertNotNil(initial.spring)
        let shape = try XCTUnwrap(paintLayers(v, "blob").compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertNil(shape.animation(forKey: "path"))
        let path = try XCTUnwrap(shape.path)
        page.clock = { start + 0.1 }
        page.sync(.motion); page.flushPendingSync()
        let running = try voice(v)
        XCTAssertNotEqual(try XCTUnwrap(shape.path), path)
        XCTAssertTrue(running.bands[0].path)
        let morph = try XCTUnwrap(running.bands[0].cycle)
        XCTAssertEqual(morph.start, try XCTUnwrap(initial.bands[0].cycle).start)
        XCTAssertEqual(morph.duration, 1 / (1.5 + 5.5 * 0.5), accuracy: 0.0001)
        XCTAssertNotNil(running.spring)
        XCTAssertTrue(running.bands[0].level)
        XCTAssertFalse(running.bands[2].level)
        v.setAndUpdate("on", .bool(false))
        let stopped = try voice(v)
        XCTAssertNil(stopped.bands[0].cycle)
        XCTAssertFalse(stopped.bands[0].level)
        XCTAssertNotNil(shape.path)
        let spring = try XCTUnwrap(stopped.spring)
        XCTAssertEqual(spring.damping, 500)
        XCTAssertEqual(spring.end, 0.1, accuracy: 1e-6)
    }

    func testBlobPathMatchesTheLegacySmoothCurveShape() {
        let points = [CGPoint(x: 0, y: 20), CGPoint(x: 14, y: 14), CGPoint(x: 20, y: 0), CGPoint(x: 14, y: -14), CGPoint(x: 0, y: -20), CGPoint(x: -14, y: -14), CGPoint(x: -20, y: 0), CGPoint(x: -14, y: 14)]
        let outline = LoomVoiceBlobGeometry.outline(points), path = CGMutablePath()
        XCTAssertEqual(outline.curves.count, 8)
        path.move(to: outline.start)
        for curve in outline.curves { path.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2) }
        XCTAssertEqual(path.boundingBoxOfPath.width, 40, accuracy: 1.5)
        XCTAssertEqual(LoomAnimationTiming.bezier(0, 0, 0.58, 1, 0), 0, accuracy: 1e-6)
        XCTAssertEqual(LoomAnimationTiming.bezier(0, 0, 0.58, 1, 1), 1, accuracy: 1e-6)
        XCTAssertEqual(LoomAnimationTiming.bezier(0, 0, 0.58, 1, 0.5), Double(CAMediaTimingFunction(name: .easeOut).value(at: 0.5)), accuracy: 1e-4)
    }

    func testVoiceBlobIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let v = try view("""
            state on = true
            VStack { VoiceBlob(level: 0.2, max: 0.3, animated: on).frame(width: 48, height: 48).id("blob") }
            """)
            let window = makeTestWindow(showing: v)
            v.updateNow()
            weakView = v
            weakLayer = try XCTUnwrap(v.attachmentLayers(id: "blob").first)
            closeTestWindow(window, detach: true)
        }
        let deadline = Date().addingTimeInterval(5)
        while (weakView != nil || weakLayer != nil) && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(weakView)
        XCTAssertNil(weakLayer)
    }
}

private extension CAMediaTimingFunction {
    func value(at x: Float) -> Float {
        var p1: [Float] = [0, 0], p2: [Float] = [0, 0]
        getControlPoint(at: 1, values: &p1)
        getControlPoint(at: 2, values: &p2)
        var lo: Float = 0, hi: Float = 1, t: Float = x
        for _ in 0 ..< 60 {
            let bx = 3 * (1 - t) * (1 - t) * t * p1[0] + 3 * (1 - t) * t * t * p2[0] + t * t * t
            if bx < x { lo = t } else { hi = t }
            t = (lo + hi) / 2
        }
        return 3 * (1 - t) * (1 - t) * t * p1[1] + 3 * (1 - t) * t * t * p2[1] + t * t * t
    }
}

final class VoiceBlobOffscreenTests: XCTestCase {
    func testOffscreenStartDoesNotSpin() throws {
        let v = try drawnTestView("""
        state on = false
        VStack { VoiceBlob(level: 0.2, max: 0.3, animated: on).frame(width: 48, height: 48).id("blob") }
        """, 200, 200)
        v.setAndUpdate("on", .bool(true))
        let l = try XCTUnwrap(paintLayers(v, "blob").compactMap { $0 as? CAShapeLayer }.first)
        let outlines = Set((0 ..< 30).compactMap { _ -> CGPath? in
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            return l.path
        })
        XCTAssertTrue((1 ... 2).contains(outlines.count), "\(outlines.count)")
    }
}
