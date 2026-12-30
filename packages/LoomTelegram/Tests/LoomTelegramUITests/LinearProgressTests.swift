import XCTest
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
import LoomTelegram

final class LinearProgressTests: WindowTestCase {
    private func makeView(_ source: String) throws -> LoomView { try mountTitled(testView(source, 300, 100)) }

    private func linearSlider(_ view: LoomView) throws -> Element {
        let bar = try XCTUnwrap(view.element(id: "bar"))
        XCTAssertEqual(view.attachmentLayers(id: "bar").count, 1)
        XCTAssertNotNil(view.attachmentLayer(id: "bar")?.sublayers?.last)
        return bar
    }

    private func preview(_ view: LoomView) throws -> CGFloat? {
        view.updateNow()
        let track = try XCTUnwrap(view.attachmentLayer(id: "bar"))
        let shown = try XCTUnwrap(track.sublayers?.last).frame.width / track.bounds.width
        return shown == (try XCTUnwrap(view.value(of: "p")?.asDouble)) ? nil : shown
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
        let v = try makeView(uiFixture("linear-ranges"))
        v.setDeveloperRasterScale(2)
        let bar = try linearSlider(v)
        let frame = v.rect(of: bar)
        let container = try XCTUnwrap(v.attachmentLayers(id: "bar").first)
        XCTAssertEqual(container.frame.offsetBy(dx: -frame.minX, dy: -frame.minY), CGRect(x: 10, y: 3.5, width: 181, height: 5))
        XCTAssertEqual(container.cornerRadius, 2.5)
        let progress = try XCTUnwrap(container.sublayers?.last)
        XCTAssertEqual(progress.frame.width, 5)
        XCTAssertEqual(container.sublayers?.count, 4)
        XCTAssertNil(v.attachmentLayers(id: "bar").first { $0 !== container })
        v.setAndUpdate("p", .double(0.5))
        XCTAssertEqual(container.sublayers?.count, 3)
        XCTAssertTrue(progress === container.sublayers?.last)
        XCTAssertEqual(progress.frame.width, 90.5)
    }

    func testDeferredScrubbingShowsTheDragAndCommitsOnRelease() throws {
        let v = try makeView(uiFixture("linear-scrub-deferred"))
        let e = try linearSlider(v)
        sendMouse(.leftMouseDown, v, e, x: 50)
        XCTAssertEqual(try preview(v) ?? -1, 0.25, accuracy: 0.001)
        sendMouse(.leftMouseDragged, v, e, x: 150)
        XCTAssertEqual(try preview(v) ?? -1, 0.75, accuracy: 0.001)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(0))
        sendMouse(.leftMouseUp, v, e, x: 160)
        v.updateNow()
        XCTAssertNil(try preview(v))
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(1))
        XCTAssertEqual(v.runtime.value(of: "p")?.asDouble ?? -1, 0.8, accuracy: 0.001)
    }

    func testScrubPhasesFollowLinearProgressControl() throws {
        let v = try makeView(uiFixture("linear-scrub-phases"))
        let e = try linearSlider(v)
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
        let v = try makeView(uiFixture("linear-scrub-live"))
        let e = try linearSlider(v)
        sendMouse(.leftMouseDown, v, e, x: 50)
        XCTAssertNil(try preview(v))
        sendMouse(.leftMouseDragged, v, e, x: 100)
        sendMouse(.leftMouseDragged, v, e, x: 120)
        sendMouse(.leftMouseUp, v, e, x: 120)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "changes"), .int(3))
    }

    private func playbackView(_ name: String, clock: @escaping () -> Double) throws -> LoomView {
        var context = plainContext()
        context.libraries = LoomLibraries.standard.merged(with: LoomLibraries())
        context.libraries.implement("time.media") { _ in .double(clock()) }
        let source = try "import time\nstate sampled = 0\non sampleClock() { sampled = time.media() }\n" + uiFixture(name)
        let view = try mountTitled(testView(source, 300, 100, context: context, trust: .app))
        try XCTUnwrap(view.rustPage).clock = clock
        XCTAssertTrue(view.runtime.handle("sampleClock"))
        XCTAssertEqual(view.value(of: "sampled")?.asDouble, clock())
        return view
    }

    private func play(_ view: LoomView, _ begin: Double, _ offset: Double, width: CGFloat, file: StaticString = #filePath, line: UInt = #line) throws {
        view.setAndUpdate("pb", .record(["duration": .double(10), "begin": .double(begin), "offset": .double(offset), "speed": .double(1)]))
        XCTAssertEqual(try XCTUnwrap(view.attachmentLayer(id: "bar")?.sublayers?.last).bounds.width, width, file: file, line: line)
        XCTAssertEqual(view.frameClock?.subscriberCount ?? 0, width == 200 ? 0 : 1, file: file, line: line)
    }

    func testPlaybackKeepsARunWithinAFifthOfASecond() throws {
        var clock = 101.0
        let v = try playbackView("linear-seek") { clock }
        try play(v, 100, 2, width: 60)
        try play(v, 101, 3.1, width: 60)
        v.setAndUpdate("p", .double(0.4))
        XCTAssertEqual(v.attachmentLayer(id: "bar")?.sublayers?.last?.bounds.width, 60)
        clock = 102
        try play(v, 102, 5, width: 100)
        v.setAndUpdate("p", .double(0.2))
        clock = 103
        v.frameClock?.deliver(clock)
        let track = try XCTUnwrap(v.attachmentLayer(id: "bar"))
        XCTAssertEqual(track.sublayers?.last?.bounds.width, 120)
        v.setAndUpdate("pb", .null)
        XCTAssertEqual(try XCTUnwrap(v.attachmentLayer(id: "bar")?.sublayers?.last).bounds.width, 40)
        XCTAssertEqual(v.frameClock?.subscriberCount, 0)
        XCTAssertNotNil(track.superlayer)
    }

    func testAFinishedRunIsNotAddedAndStopsTheRunningOne() throws {
        let v = try playbackView("linear-stop") { 101 }
        try play(v, 100, 2, width: 60)
        try play(v, 100, 9.5, width: 200)
        try play(v, 100, 9.6, width: 200)
    }

    func testWithoutLinearTheSliderIsUnchanged() throws {
        let v = try makeView(uiFixture("linear-plain"))
        let track = try XCTUnwrap(v.attachmentLayers(id: "bar").first)
        XCTAssertEqual(try XCTUnwrap(v.element(id: "bar")).style.linear, .null)
        XCTAssertNotNil(track.superlayer)
        XCTAssertEqual(try XCTUnwrap(track.sublayers?.last).frame.width, 100)
    }

    func testLinearBarIsFreed() throws {
        weak var weakView: LoomView?
        weak var weakLayer: CALayer?
        try autoreleasepool {
            let v = try makeView(uiFixture("linear-free"))
            weakView = v
            weakLayer = try XCTUnwrap(v.attachmentLayer(id: "bar"))
            closeTestWindows(detach: true)
        }
        let deadline = Date().addingTimeInterval(1.5)
        while (weakView != nil || weakLayer != nil) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(weakView)
        XCTAssertNil(weakLayer)
    }
}
