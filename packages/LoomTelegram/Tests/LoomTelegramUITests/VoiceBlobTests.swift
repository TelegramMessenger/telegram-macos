import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class VoiceBlobTests: XCTestCase {
    func view(_ source: String) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        view.updateNow()
        return view
    }

    func blobLayer(_ v: LoomView) throws -> VoiceBlobLayer {
        let e = try XCTUnwrap(v.element(id: "blob"))
        return try XCTUnwrap(e.renderObject as? VoiceBlobLayer)
    }

    func testVoiceBlobBuildsThreeShapesWithLegacyColoursAndScales() throws {
        let v = try view("""
        state level = 0
        state on = false
        VStack { VoiceBlob(level: level, max: 0.3, animated: on).frame(width: 48, height: 48).color("#ff0000").id("blob") }
        """)
        let l = try blobLayer(v)
        XCTAssertEqual(l.blobs.count, 3)
        XCTAssertEqual(l.blobs[2].config.isCircle, true)
        XCTAssertEqual(l.blobs[1].config.minScale, 0.7)
        XCTAssertEqual(l.blobs[0].config.maxScale, 0.9)
        XCTAssertEqual(l.blobs[2].shape.fillColor?.alpha, 1)
        XCTAssertEqual(l.blobs[1].shape.fillColor?.alpha ?? 0, 0.3, accuracy: 0.001)
        XCTAssertEqual(l.blobs[0].shape.fillColor?.alpha ?? 0, 0.15, accuracy: 0.001)
        XCTAssertNil(l.blobs[0].shape.path)
        XCTAssertNil(l.blobs[0].shape.animation(forKey: VoiceBlobShape.morphKey))
    }

    func testStartMorphsWithOneKeyframeAnimationPerCycleAndStopFreezesTheShape() throws {
        let random = VoiceBlobShape.random
        VoiceBlobShape.random = LoomVoiceBlobRandom(seed: 7)
        defer { VoiceBlobShape.random = random }
        let v = try view("""
        state level = 0
        state on = false
        VStack { VoiceBlob(level: level, max: 0.3, animated: on).frame(width: 48, height: 48).id("blob") }
        """)
        let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = v
        defer { window.contentView = nil; window.close() }
        v.runtime.set("level", .double(0.15))
        v.runtime.set("on", .bool(true))
        v.updateNow()
        let l = try blobLayer(v)
        XCTAssertNotNil(l.waves.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertNil(l.blobs[0].shape.animation(forKey: VoiceBlobShape.morphKey))
        let deadline = Date().addingTimeInterval(5)
        while l.playback.isPending && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertFalse(l.playback.isPending)
        XCTAssertTrue(l.playback.isActive)
        let morph = try XCTUnwrap(l.blobs[0].shape.animation(forKey: VoiceBlobShape.morphKey) as? CAKeyframeAnimation)
        XCTAssertEqual(morph.duration, 1 / (1.5 + 5.5 * 0.5), accuracy: 0.0001)
        XCTAssertNotNil(l.waves.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertNotNil(l.blobs[0].shape.animation(forKey: VoiceBlobShape.levelKey))
        XCTAssertNil(l.blobs[2].shape.animation(forKey: VoiceBlobShape.levelKey))
        v.runtime.set("on", .bool(false))
        v.updateNow()
        XCTAssertNil(l.blobs[0].shape.animation(forKey: VoiceBlobShape.morphKey))
        XCTAssertNil(l.blobs[0].shape.animation(forKey: VoiceBlobShape.levelKey))
        XCTAssertNotNil(l.blobs[0].shape.path)
        let spring = try XCTUnwrap(l.waves.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual(spring.damping, 500)
        XCTAssertFalse(spring.isRemovedOnCompletion)
    }

    func testBlobPathMatchesTheLegacySmoothCurveShape() {
        let points = [CGPoint(x: 0, y: 20), CGPoint(x: 14, y: 14), CGPoint(x: 20, y: 0), CGPoint(x: 14, y: -14), CGPoint(x: 0, y: -20), CGPoint(x: -14, y: -14), CGPoint(x: -20, y: 0), CGPoint(x: -14, y: 14)]
        let outline = LoomVoiceBlobGeometry.outline(points), path = CGMutablePath()
        XCTAssertEqual(outline.curves.count, 8)
        path.move(to: outline.start)
        for curve in outline.curves { path.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2) }
        XCTAssertEqual(path.boundingBoxOfPath.width, 40, accuracy: 1.5)
        XCTAssertEqual(LoomVoiceBlobGeometry.easeOut(0), 0, accuracy: 1e-6)
        XCTAssertEqual(LoomVoiceBlobGeometry.easeOut(1), 1, accuracy: 1e-6)
        XCTAssertEqual(LoomVoiceBlobGeometry.easeOut(0.5), Double(CAMediaTimingFunction(name: .easeOut).value(at: 0.5)), accuracy: 1e-4)
    }

    func testVoiceBlobIsFreedWithTheView() throws {
        weak var weakView: LoomView?
        weak var weakLayer: VoiceBlobLayer?
        try autoreleasepool {
            let v = try view("""
            state on = true
            VStack { VoiceBlob(level: 0.2, max: 0.3, animated: on).frame(width: 48, height: 48).id("blob") }
            """)
            let window = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = v
            v.updateNow()
            weakView = v
            weakLayer = try blobLayer(v)
            window.contentView = nil
            window.close()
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
        let doc = try Document(data: LoomCompiler.compile("""
        state on = false
        VStack { VoiceBlob(level: 0.2, max: 0.3, animated: on).frame(width: 48, height: 48).id("blob") }
        """, prelude: LoomPrelude.telegram).encoded())
        let v = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        v.updateNow()
        v.runtime.set("on", .bool(true))
        v.updateNow()
        let l = try XCTUnwrap(v.element(id: "blob")?.renderObject as? VoiceBlobLayer)
        let outlines = Set((0 ..< 30).compactMap { _ -> CGPath? in
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            return l.blobs[0].shape.path
        })
        XCTAssertTrue((1 ... 2).contains(outlines.count), "\(outlines.count)")
    }
}
