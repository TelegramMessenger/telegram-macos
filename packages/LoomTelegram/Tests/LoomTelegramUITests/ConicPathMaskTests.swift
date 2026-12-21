import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class ConicPathMaskTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, window: Bool = false) throws -> LoomView {
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.trust = .app
        if window {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
            w.isReleasedWhenClosed = false
            w.contentView = view
            windows.append(w)
        }
        view.updateNow()
        return view
    }

    private func layer(_ view: LoomView, _ id: String) throws -> LoomLayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? LoomLayer)
    }

    private func gradient(_ view: LoomView, _ id: String) throws -> LoomGradientLayer {
        try XCTUnwrap(Renderer.gradientLayers(layer(view, id)).first)
    }

    private func mask(_ view: LoomView, _ id: String) throws -> LoomPathMask {
        try XCTUnwrap(Renderer.pathMask(layer(view, id)))
    }

    private func assertPoint(_ value: Any?, _ x: CGFloat, _ y: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        guard let p = (value as? NSValue)?.pointValue else { return XCTFail("not a point", file: file, line: line) }
        XCTAssertEqual(p.x, x, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(p.y, y, accuracy: 1e-6, file: file, line: line)
    }

    func testTheModelParsesListTracksAlone() throws {
        let k = try XCTUnwrap(LoomKeyframes.parse(.record([
            "path": .list([.string("M0 0 L1 1"), .string("M0 1 L1 0"), .int(3)]),
            "gradientColors": .list([.list([.string("#ff0000"), .string("#00ff00")]), .list([.string("#00ff00"), .string("#ff0000")])]),
            "gradientStops": .list([.list([.int(0), .int(1)]), .string("x"), .list([.double(0.2), .int(1)])]),
            "times": .list([.int(0), .int(1)]),
            "pathCurve": .string("easeIn"),
        ])))
        XCTAssertTrue(k.values.isEmpty)
        XCTAssertEqual(k.lists["path"]?.count, 2)
        XCTAssertEqual(k.lists["gradientColors"]?.count, 2)
        XCTAssertEqual(k.lists["gradientStops"]?.count, 2)
        XCTAssertEqual(k.times, [0, 1])
        XCTAssertEqual(k.trackCurves["path"], .named("easeIn"))
        XCTAssertEqual(k.trackCount, 3)
    }

    func testTracksTakeUpToTheFrameCap() throws {
        let many = Value.list((0..<(LoomKeyframes.maxFrames * 2)).map { Value.int($0) })
        let k = try XCTUnwrap(LoomKeyframes.parse(.record(["lineWidth": many, "startAngle": many])))
        XCTAssertEqual(k.values["lineWidth"]?.count, LoomKeyframes.maxFrames)
        XCTAssertEqual(k.values["startAngle"]?.count, LoomKeyframes.maxFrames)
        XCTAssertTrue(LoomKeyframes.shapeTracks.contains("lineWidth"))
    }

    func testConicGradientMatchesTheLegacyPoints() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 120, height: 40).gradient(type: "conic", colors: ["#ff0000", "#00ff00", "#0000ff"], locations: [0, 0.4, 1], center: [0.5, 0.5], startAngle: 0).id("legacy")
            Rect().frame(width: 40, height: 40).gradient(type: "conic", colors: ["#ff0000", "#0000ff"], center: [0.25, 0.75], startAngle: 1.5707963267948966).id("turned")
            Rect().frame(width: 40, height: 40).gradient(type: "conic", colors: ["#ff0000", "#0000ff"], start: [0.5, 0.5], end: [0.5, 0]).id("raw")
        }
        """)
        let legacy = try gradient(view, "legacy")
        XCTAssertEqual(legacy.type.rawValue, "conic")
        XCTAssertEqual(legacy.startPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(legacy.endPoint, CGPoint(x: 1, y: 0.5))
        XCTAssertEqual(legacy.locations, [0, 0.4, 1])
        XCTAssertEqual(legacy.colors?.count, 3)
        let turned = try gradient(view, "turned")
        XCTAssertEqual(turned.startPoint, CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(turned.endPoint.x, 0.25, accuracy: 1e-9)
        XCTAssertEqual(turned.endPoint.y, 1.25, accuracy: 1e-9)
        let raw = try gradient(view, "raw")
        XCTAssertEqual(raw.startPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(raw.endPoint, CGPoint(x: 0.5, y: 0))
    }

    func testPlainGradientsAndMasksStayAsBefore() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 40, height: 40).gradient(colors: ["#ff0000", "#0000ff"], stops: [0, 1]).id("axial")
            Rect().frame(width: 40, height: 40).mask("circle").id("circle")
        }
        """)
        let axial = try gradient(view, "axial")
        XCTAssertEqual(axial.type.rawValue, CAGradientLayerType.axial.rawValue)
        XCTAssertNil(try layer(view, "axial").mask)
        let circle = try layer(view, "circle")
        XCTAssertFalse(circle.mask is LoomPathMask)
        XCTAssertNil(Renderer.pathMask(circle))
    }

    func testGradientColorTrackPlaysTheAuroraFlow() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 120, height: 40).gradient(type: "conic", colors: ["#111111", "#222222", "#333333", "#111111"]).keyframes(gradientColors: [["#111111", "#222222", "#333333", "#111111"], ["#222222", "#333333", "#111111", "#222222"], ["#333333", "#111111", "#222222", "#333333"], ["#111111", "#222222", "#333333", "#111111"]], gradientStops: [[0, 0.3, 0.6, 1], [0, 0.4, 0.7, 1], [0, 0.3, 0.6, 1], [0, 0.3, 0.6, 1]], duration: 9, repeat: true).id("aura")
        }
        """)
        let g = try gradient(view, "aura")
        let colors = try XCTUnwrap(g.animation(forKey: "loom.kf.gradientColors") as? CAKeyframeAnimation)
        XCTAssertEqual(colors.keyPath, "colors")
        XCTAssertEqual(colors.values?.count, 4)
        XCTAssertEqual((colors.values?[1] as? [CGColor])?.count, 4)
        XCTAssertEqual(colors.duration, 9, accuracy: 1e-9)
        XCTAssertEqual(colors.repeatCount, .infinity)
        let stops = try XCTUnwrap(g.animation(forKey: "loom.kf.gradientStops") as? CAKeyframeAnimation)
        XCTAssertEqual(stops.keyPath, "locations")
        XCTAssertEqual(stops.values?[1] as? [NSNumber], [0, 0.4, 0.7, 1])
    }

    func testMismatchedColorCountsAreIgnored() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 40, height: 40).gradient(type: "conic", colors: ["#111111", "#222222"]).keyframes(gradientColors: [["#111111", "#222222", "#333333"], ["#333333", "#111111", "#222222"]], duration: 1).id("g")
        }
        """)
        XCTAssertNil(try gradient(view, "g").animation(forKey: "loom.kf.gradientColors"))
    }

    func testStartAngleTurnsAlongTheCircle() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 40, height: 40).gradient(type: "conic", colors: ["#ff0000", "#0000ff"]).keyframes(startAngle: [0, 6.283185307179586], duration: 2, repeat: true).id("spin")
        }
        """)
        let g = try gradient(view, "spin")
        let a = try XCTUnwrap(g.animation(forKey: "loom.kf.startAngle") as? CAKeyframeAnimation)
        XCTAssertEqual(a.keyPath, "endPoint")
        XCTAssertEqual(a.values?.count, 25)
        XCTAssertEqual(a.keyTimes?.count, 25)
        XCTAssertEqual(a.keyTimes?.last?.doubleValue ?? 0, 1, accuracy: 1e-9)
        assertPoint(a.values?.first, 1, 0.5)
        assertPoint(a.values?[6], 0.5, 1)
        assertPoint(a.values?[12], 0, 0.5)
        assertPoint(a.values?.last, 1, 0.5)
        XCTAssertEqual(a.repeatCount, .infinity)
    }

    func testEasedStartAngleSegmentsAreSampled() {
        let ease = CAMediaTimingFunction(name: .easeInEaseOut)
        let (points, times) = Renderer.conicSamples([0, 0.1], times: nil, center: CGPoint(x: 0.5, y: 0.5), curve: { _ in ease })
        XCTAssertEqual(points.count, 9)
        XCTAssertEqual(times.first, 0)
        XCTAssertEqual(times.last ?? 0, 1, accuracy: 1e-9)
        let linear = CAMediaTimingFunction(name: .linear)
        XCTAssertEqual(Renderer.conicSamples([0, 0.1], times: nil, center: .zero, curve: { _ in linear }).0.count, 2)
    }

    func testStrokedPathMaskUsesElementPoints() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 100, height: 40).background("#ff0000").mask(path: "M10 10 L90 10 L90 30", stroke: 1.8, cap: "round", join: "round").id("ribbon")
        }
        """)
        let m = try mask(view, "ribbon")
        XCTAssertNil(m.fillColor)
        XCTAssertNotNil(m.strokeColor)
        XCTAssertEqual(m.lineWidth, 1.8, accuracy: 1e-9)
        XCTAssertEqual(m.lineCap, .round)
        XCTAssertEqual(m.lineJoin, .round)
        XCTAssertEqual(m.frame, try layer(view, "ribbon").bounds)
        XCTAssertEqual(m.path?.boundingBoxOfPath, CGRect(x: 10, y: 10, width: 80, height: 20))
    }

    func testFilledEvenOddPathMaskCutsTheField() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 100, height: 60).background("#ff0000").mask(["path": "M0 0 H100 V60 H0 Z M30 30 H70 V40 H30 Z", "fillRule": "evenOdd"]).id("exterior")
        }
        """)
        let m = try mask(view, "exterior")
        XCTAssertNotNil(m.fillColor)
        XCTAssertNil(m.strokeColor)
        XCTAssertEqual(m.fillRule, .evenOdd)
        XCTAssertTrue(m.path?.contains(CGPoint(x: 5, y: 5), using: .evenOdd) ?? false)
        XCTAssertFalse(m.path?.contains(CGPoint(x: 50, y: 35), using: .evenOdd) ?? true)
    }

    func testMaskPathAndWidthMorphOnTheRenderServer() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 100, height: 40).background("#ff0000").mask(path: "M10 10 L90 10", stroke: 2, cap: "round").keyframes(path: ["M10 10 L90 10", "M10 14 L90 6", "M10 10 L90 10"], lineWidth: [2, 4, 2], opacity: [0.2, 0.6, 0.2], duration: 1.35, repeat: true).id("ripple")
            Rect().frame(width: 100, height: 40).mask(path: "M10 10 L90 10", stroke: 2).keyframes(path: ["M10 10 L90 10", "M10 10 L50 20 L90 10"], duration: 1).id("jump")
        }
        """)
        let m = try mask(view, "ripple")
        let path = try XCTUnwrap(m.animation(forKey: "loom.kf.path") as? CAKeyframeAnimation)
        XCTAssertEqual(path.keyPath, "path")
        XCTAssertEqual(path.values?.count, 3)
        XCTAssertNotEqual(path.calculationMode, .discrete)
        XCTAssertEqual(path.repeatCount, .infinity)
        let width = try XCTUnwrap(m.animation(forKey: "loom.kf.lineWidth") as? CAKeyframeAnimation)
        XCTAssertEqual(width.keyPath, "lineWidth")
        XCTAssertEqual(width.values as? [NSNumber], [2, 4, 2])
        XCTAssertNotNil(try layer(view, "ripple").animation(forKey: "loom.kf.opacity"))
        let jump = try XCTUnwrap(try mask(view, "jump").animation(forKey: "loom.kf.path") as? CAKeyframeAnimation)
        XCTAssertEqual(jump.calculationMode, .discrete)
    }

    func testStaticMaskChangesKeepTheMaskAndItsTimeline() throws {
        let view = try makeView("""
        state w = 2
        ZStack {
            Rect().frame(width: 100, height: 40).mask(path: "M10 10 L90 10", stroke: w).keyframes(path: ["M10 10 L90 10", "M10 14 L90 6"], duration: 1, repeat: true).id("m")
        }
        """)
        let before = try mask(view, "m")
        view.runtime.set("w", .int(3))
        view.updateNow()
        let after = try mask(view, "m")
        XCTAssertTrue(before === after)
        XCTAssertEqual(after.lineWidth, 3, accuracy: 1e-9)
        XCTAssertNotNil(after.animation(forKey: "loom.kf.path"))
    }

    func testRemovingTheKeyframesStopsMaskAndGradientTracks() throws {
        let view = try makeView("""
        state on = true
        ZStack {
            if on {
                Rect().frame(width: 100, height: 40).gradient(type: "conic", colors: ["#111111", "#222222"]).mask(path: "M10 10 L90 10", stroke: 2).keyframes(path: ["M10 10 L90 10", "M10 14 L90 6"], lineWidth: [2, 3], gradientColors: [["#111111", "#222222"], ["#222222", "#111111"]], startAngle: [0, 1], duration: 1, repeat: on).id("a")
            } else {
                Rect().frame(width: 100, height: 40).gradient(type: "conic", colors: ["#111111", "#222222"]).mask(path: "M10 10 L90 10", stroke: 2).id("a")
            }
        }
        """)
        XCTAssertNotNil(try gradient(view, "a").animation(forKey: "loom.kf.gradientColors"))
        view.runtime.set("on", .bool(false))
        view.updateNow()
        let g = try gradient(view, "a")
        let m = try mask(view, "a")
        XCTAssertNil(g.animation(forKey: "loom.kf.gradientColors"))
        XCTAssertNil(g.animation(forKey: "loom.kf.startAngle"))
        XCTAssertNil(m.animation(forKey: "loom.kf.path"))
        XCTAssertNil(m.animation(forKey: "loom.kf.lineWidth"))
    }

    func testInactiveWindowsPauseEndlessMaskTracks() throws {
        let view = try makeView("""
        ZStack {
            Rect().frame(width: 100, height: 40).mask(path: "M10 10 L90 10", stroke: 2).keyframes(path: ["M10 10 L90 10", "M10 14 L90 6"], duration: 1, repeat: true).id("m")
        }
        """, window: true)
        let m = try mask(view, "m")
        view.pausesWhenInactive = true
        XCTAssertEqual(m.speed, 0)
        view.pausesWhenInactive = false
        XCTAssertEqual(m.speed, 1)
    }

    func testPathElementMorphsWithItsOwnFit() throws {
        let view = try makeView("""
        ZStack {
            Path("M0 0 L10 10").frame(width: 40, height: 40).border(.accent, 2).keyframes(path: ["M0 0 L10 10", "M0 10 L10 0"], lineWidth: [2, 4], duration: 1).id("p")
        }
        """)
        let l = try layer(view, "p")
        let shape = try XCTUnwrap(Renderer.pathLayers(l).first)
        let morph = try XCTUnwrap(shape.animation(forKey: "loom.kf.path") as? CAKeyframeAnimation)
        let first = (morph.values?.first as! CGPath)
        XCTAssertEqual(first.boundingBoxOfPath, shape.path?.boundingBoxOfPath)
        XCTAssertNotNil(shape.animation(forKey: "loom.kf.lineWidth"))
    }
}
