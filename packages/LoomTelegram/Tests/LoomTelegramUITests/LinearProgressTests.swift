import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LinearProgressTests: WindowTestCase {
    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        mountWindow(view, titled: true)
        view.updateNow()
        return view
    }

    private func bar(_ view: LoomView) throws -> (Element, BarLayer, LoomLinearBar) {
        let e = try XCTUnwrap(view.element(id: "bar"))
        let l = try XCTUnwrap(e.renderObject as? BarLayer)
        return (e, l, try XCTUnwrap(l.linear))
    }

    func testOptionsParseTheLegacySettings() {
        let o = LoomLinearOptions(.record(["align": .string("center"), "round": .bool(true), "radius": .int(0), "minimum": .bool(true), "fetching": .double(0.5), "ranges": .list([.list([.double(0.1), .double(0.4)]), .list([.double(0.9), .double(0.2)])]), "preview": .double(0.7), "scrubber": .string("x"), "live": .bool(false)]))
        XCTAssertEqual(o.align, .center)
        XCTAssertTrue(o.round)
        XCTAssertEqual(o.radius, 0)
        XCTAssertTrue(o.minimum)
        XCTAssertEqual(o.ranges, [0.1 ..< 0.4])
        XCTAssertEqual(o.preview, 0.7)
        XCTAssertFalse(o.live)
        XCTAssertEqual(LoomLinearOptions.playback(.record(["duration": .double(10), "offset": .double(4), "speed": .double(1.5), "seek": .int(3)])), LoomLinearOptions.Playback(duration: 10, begin: nil, offset: 4, speed: 1.5, seek: 3))
        XCTAssertNil(LoomLinearOptions.playback(.null))
        XCTAssertEqual(LoomLinearOptions(.null).align, .bottom)
        XCTAssertTrue(LoomLinearOptions(.null).live)
    }

    func testLayoutFollowsLinearProgressControl() throws {
        let v = try makeView("""
        state p = 0.004
        VStack { Slider(p, lineWidth: 5).linear(["align": "center", "round": true, "minimum": true, "ranges": [[0, 0.5]]]).frame(width: 201, height: 12).padding(leading: 10, trailing: 10).id("bar") }
        """)
        v.renderer.scale = 2
        v.forceFullRender()
        let (_, l, b) = try bar(v)
        XCTAssertEqual(b.container.frame, CGRect(x: 10, y: 3.5, width: 181, height: 5))
        XCTAssertEqual(b.container.cornerRadius, 2.5)
        let progress = try XCTUnwrap(b.container.sublayers?.last)
        XCTAssertEqual(progress.frame.width, 5)
        XCTAssertEqual(b.container.sublayers?.count, 4)
        XCTAssertNil(l.track.superlayer)
        v.runtime.set("p", .double(0.5))
        v.updateNow()
        XCTAssertEqual(b.container.sublayers?.count, 3)
        XCTAssertEqual(progress.frame.width, 90.5)
    }

    func testDeferredScrubbingShowsTheDragAndCommitsOnRelease() throws {
        let v = try makeView("""
        state p = 0.1
        state changes = 0
        VStack { Slider(p, lineWidth: 4).linear(["live": false]).onChange { p = newValue; changes = changes + 1 }.frame(width: 200, height: 10).id("bar") }
        """)
        let (e, _, b) = try bar(v)
        sendMouse(.leftMouseDown, v, e, x: 50)
        XCTAssertEqual(b.scrubbing ?? -1, 0.25, accuracy: 0.001)
        sendMouse(.leftMouseDragged, v, e, x: 150)
        XCTAssertEqual(b.scrubbing ?? -1, 0.75, accuracy: 0.001)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(0))
        sendMouse(.leftMouseUp, v, e, x: 160)
        v.updateNow()
        XCTAssertNil(b.scrubbing)
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(1))
        XCTAssertEqual(v.runtime.value(of: "p")?.asDouble ?? -1, 0.8, accuracy: 0.001)
    }

    func testScrubPhasesFollowLinearProgressControl() throws {
        let v = try makeView("""
        state p = 0.1
        state phases = ""
        state last = -1
        state changes = 0
        VStack { Slider(p, lineWidth: 4).linear(["live": false]).padding(h: 10).onChange { p = newValue; changes = changes + 1 }.onScrub { phases = phases + phase + ","; last = value }.frame(width: 200, height: 10).id("bar") }
        """)
        let (e, _, _) = try bar(v)
        sendMouse(.mouseMoved, v, e, x: 55)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "phases"), .string("hover,"))
        XCTAssertEqual(v.runtime.value(of: "last")?.asDouble ?? -1, 0.25, accuracy: 0.001)
        sendMouse(.leftMouseDown, v, e, x: 55)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "phases"), .string("hover,start,move,"))
        XCTAssertEqual(v.runtime.value(of: "last"), .null)
        sendMouse(.leftMouseDragged, v, e, x: 145)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "phases"), .string("hover,start,move,hover,move,"))
        XCTAssertEqual(v.runtime.value(of: "last")?.asDouble ?? -1, 0.75, accuracy: 0.001)
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(0))
        sendMouse(.leftMouseUp, v, e, x: 154)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "phases"), .string("hover,start,move,hover,move,end,move,"))
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(1))
        sendMouse(.mouseMoved, v, e, x: -30)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "phases"), .string("hover,start,move,hover,move,end,move,hover,"))
        XCTAssertEqual(v.runtime.value(of: "last"), .null)
    }

    func testLiveScrubbingWritesEveryDrag() throws {
        let v = try makeView("""
        state p = 0.1
        state changes = 0
        VStack { Slider(p, lineWidth: 4).linear(["align": "center"]).onChange { p = newValue; changes = changes + 1 }.frame(width: 200, height: 10).id("bar") }
        """)
        let (e, _, b) = try bar(v)
        sendMouse(.leftMouseDown, v, e, x: 50)
        XCTAssertNil(b.scrubbing)
        sendMouse(.leftMouseDragged, v, e, x: 100)
        sendMouse(.leftMouseDragged, v, e, x: 120)
        sendMouse(.leftMouseUp, v, e, x: 120)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(3))
    }

    func testPlaybackKeepsARunWithinAFifthOfASecond() throws {
        let v = try makeView("""
        state pb = null
        state p = 0.2
        VStack { Slider(p, lineWidth: 2).linear(["align": "bottom"]).playback(pb).frame(width: 200, height: 2).id("bar") }
        """)
        let (_, l, b) = try bar(v)
        var clock: CFTimeInterval = 101
        b.now = { clock }
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(100), "offset": .double(2), "speed": .double(1)]))
        v.updateNow()
        let progress = try XCTUnwrap(b.container.sublayers?.last)
        let first = try XCTUnwrap(progress.animation(forKey: LoomLinearBar.widthKey))
        XCTAssertTrue(b.isPlaying)
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(101), "offset": .double(3.1), "speed": .double(1)]))
        v.updateNow()
        XCTAssertTrue(progress.animation(forKey: LoomLinearBar.widthKey) === first)
        clock = 102
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(102), "offset": .double(5), "speed": .double(1)]))
        v.updateNow()
        let second = try XCTUnwrap(progress.animation(forKey: LoomLinearBar.widthKey) as? CABasicAnimation)
        XCTAssertFalse(second === first)
        XCTAssertEqual(second.timeOffset, 5)
        XCTAssertEqual(second.beginTime, 102)
        v.runtime.set("p", .double(0.2))
        v.updateNow()
        XCTAssertTrue(progress.animation(forKey: LoomLinearBar.widthKey) === second)
        v.runtime.set("pb", .null)
        v.updateNow()
        XCTAssertNil(progress.animation(forKey: LoomLinearBar.widthKey))
        XCTAssertFalse(b.isPlaying)
        l.resetLinear()
        XCTAssertNil(l.linear)
        XCTAssertNotNil(l.track.superlayer)
    }

    func testAFinishedRunIsNotAddedAndStopsTheRunningOne() throws {
        let v = try makeView("""
        state pb = null
        VStack { Slider(0.2, lineWidth: 2).linear(["align": "bottom"]).playback(pb).frame(width: 200, height: 2).id("bar") }
        """)
        let (_, _, b) = try bar(v)
        b.now = { 101 }
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(100), "offset": .double(2), "speed": .double(1)]))
        v.updateNow()
        let progress = try XCTUnwrap(b.container.sublayers?.last)
        XCTAssertNotNil(progress.animation(forKey: LoomLinearBar.widthKey))
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(100), "offset": .double(9.5), "speed": .double(1)]))
        v.updateNow()
        XCTAssertNil(progress.animation(forKey: LoomLinearBar.widthKey))
        XCTAssertFalse(b.isPlaying)
        XCTAssertEqual(progress.bounds.width, 200)
        v.runtime.set("pb", .record(["duration": .double(10), "begin": .double(100), "offset": .double(9.6), "speed": .double(1)]))
        v.updateNow()
        XCTAssertNil(progress.animation(forKey: LoomLinearBar.widthKey))
    }

    func testWithoutLinearTheSliderIsUnchanged() throws {
        let v = try makeView("""
        state p = 0.5
        VStack { Slider(p, lineWidth: 3).frame(width: 200, height: 20).id("bar") }
        """)
        let l = try XCTUnwrap(v.element(id: "bar")?.renderObject as? BarLayer)
        XCTAssertNil(l.linear)
        XCTAssertNotNil(l.track.superlayer)
        XCTAssertEqual(l.fill.frame.width, 100)
    }

    func testLinearBarIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let v = try makeView("""
            state pb = ["duration": 10, "offset": 2, "speed": 1]
            VStack { Slider(0.3, lineWidth: 2).linear(["ranges": [[0, 1]]]).playback(pb).frame(width: 200, height: 2).id("bar") }
            """)
            weakView = v
            weakLayer = try XCTUnwrap(v.element(id: "bar")?.renderObject as? CALayer)
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(1.5)
        while (weakView != nil || weakLayer != nil) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView)
        XCTAssertNil(weakLayer)
    }
}
