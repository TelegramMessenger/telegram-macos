import AppKit
import XCTest
@testable import LoomCore
@_spi(LoomTools) @testable import LoomUI
import LoomTelegram

final class PreciseSliderTests: WindowTestCase {
    private func makeView(_ source: String) throws -> any LoomPageView { try mountTitled(testView(source, 401)) }

    private func mouse(_ type: NSEvent.EventType, _ view: any LoomPageView, _ e: Element, at fraction: CGFloat) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + r.width * fraction, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func floorPixels(_ v: CGFloat, _ scale: CGFloat) -> CGFloat { floor(v * scale) / scale }

    func testLinearSliderLaysOutLikeLinearProgressControl() throws {
        let view = try makeView("VStack { Slider(0.37, lineWidth: 3).id(\"slider\").frame(height: 20).fillWidth() }.padding(h: 20)")
        for scale in [2.0, 1.0] as [CGFloat] {
            let page = try XCTUnwrap(view as? LoomMacPageView)
            if page.prepareScale(.init(percent: 100, backing: scale)) { page.renderAtNewScale() }
            let slider = view.rect(of: try XCTUnwrap(view.element(withId: "slider")))
            let layer = try sliderPaint(view)
            let ink = try XCTUnwrap(layer.track.sublayers?.last)
            XCTAssertEqual(layer.knob.contentsScale, scale)
            let w = slider.width
            XCTAssertEqual(w, 361)
            let fill = floorPixels(w * 0.37, scale)
            XCTAssertEqual(layer.track.frame.offsetBy(dx: -slider.minX, dy: -slider.minY), CGRect(x: 0, y: floorPixels(8.5, scale), width: w, height: 3))
            XCTAssertEqual(ink.frame.offsetBy(dx: -layer.track.bounds.minX, dy: -layer.track.bounds.minY), CGRect(x: 0, y: 0, width: fill, height: 3))
            XCTAssertTrue(ink.superlayer === layer.track, "the track clips the fill, as LinearProgressControl's container View does")
            XCTAssertEqual(layer.track.cornerCurve, .continuous)
            XCTAssertEqual(layer.track.cornerRadius, 1.5)
            XCTAssertEqual(ink.cornerCurve, .continuous)
            XCTAssertEqual(layer.knob.frame.offsetBy(dx: -slider.minX, dy: -slider.minY), CGRect(x: fill - 10, y: 0, width: 20, height: 20))
            XCTAssertNotNil(layer.knob.contents)
            XCTAssertEqual(layer.knob.shadowOpacity, 0)
            XCTAssertNil(layer.knob.backgroundColor)
        }
    }

    func testKnobStaysInsideTheTrackAtTheEnds() throws {
        for (value, x) in [(0.0, 0.0), (0.01, 0.0), (1.0, 341.0)] as [(Double, CGFloat)] {
            let view = try makeView("VStack { Slider(\(value), lineWidth: 3).id(\"slider\").frame(height: 20).fillWidth() }.padding(h: 20)")
            let layer = try sliderPaint(view)
            XCTAssertEqual(layer.knob.frame.minX - view.rect(of: try firstElement(view, .slider)).minX, x, "value \(value)")
        }
    }

    func testDefaultSliderLooksAsBefore() throws {
        let view = try makeView("state v = 0.5\nVStack { Slider(value: $v).id(\"slider\").fillWidth() }")
        let layer = try sliderPaint(view)
        XCTAssertEqual(layer.track.frame.height, 4)
        XCTAssertNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertEqual(layer.knob.frame.width, view.rect(of: try firstElement(view, .slider)).height)
    }

    func testPooledLinearLayerComesBackAsADefaultSlider() throws {
        let view = try makeView("state linear = true\nstate v = 0.5\nVStack { if linear { Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth() } else { Slider(value: $v).id(\"slider\").fillWidth() } }")
        view.setAndUpdate("linear", .bool(false))
        let layer = try sliderPaint(view)
        XCTAssertNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertNotNil(layer.knob.backgroundColor)
        XCTAssertEqual(layer.track.frame.height, 4)
    }

    func testClickChangesNothingUntilTheMouseMovesAndReleaseCommits() throws {
        let view = try makeView("state got = []\nVStack { Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth().id(\"target\").onChange { got.append(newValue) } }.padding(h: 20)")
        let slider = try XCTUnwrap(view.element(withId: "target"))
        func got() -> [Double] { (view.value(of: "got")?.asList ?? []).compactMap { $0.asDouble } }
        view.mouseDown(with: mouse(.leftMouseDown, view, slider, at: 0.1))
        view.updateNow()
        XCTAssertEqual(got(), [], "mouse-down alone changes nothing, like LinearProgressControl with liveScrobbling")
        view.mouseDragged(with: mouse(.leftMouseDragged, view, slider, at: 0.3))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, slider, at: 1.4))
        view.mouseUp(with: mouse(.leftMouseUp, view, slider, at: 0.6))
        view.updateNow()
        let values = got()
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(try XCTUnwrap(values.first), 0.3, accuracy: 0.003)
        XCTAssertEqual(try XCTUnwrap(values.dropFirst(1).first), 1)
        XCTAssertEqual(try XCTUnwrap(values.dropFirst(2).first), 0.6, accuracy: 0.003)
    }

    func testBoundSliderStillMovesOnMouseDown() throws {
        let view = try makeView("state v = 0.0\nVStack { Slider(value: $v).frame(height: 22).fillWidth() }")
        let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
        view.mouseDown(with: mouse(.leftMouseDown, view, slider, at: 0.25))
        view.mouseUp(with: mouse(.leftMouseUp, view, slider, at: 0.25))
        XCTAssertEqual(view.value(of: "v")?.asDouble ?? 0, 0.25, accuracy: 0.01)
    }

    func testRowHeightsFollowLegacy() throws {
        for (args, height) in [("value: 0.5, id: \"p\"", 40.0), ("value: 0.5, id: \"p\", markers: [\"1\", \"9\"]", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\"", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\", editable: true", 68.0)] as [(String, CGFloat)] {
            let view = try makeView("Screen { Card { PreciseSliderRow(\(args)) } }")
            let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
            var box: Element? = slider.parent
            while let b = box, b.kind != .zstack { box = b.parent }
            let frame = view.rect(of: try XCTUnwrap(box))
            XCTAssertEqual(frame.height, height, args)
            XCTAssertEqual(view.rect(of: slider).maxY - frame.minY, height == 40 ? 30 : height - 10, args)
        }
    }

    func testRowEmitsUpdatesAndEdit() throws {
        let view = try makeView("Screen { Card { PreciseSliderRow(value: 0.25, id: \"price\", markers: [\"1\", \"100\"], showValue: \"25 Stars\", valueDetail: \"~$0.3\", editable: true) } }")
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
        view.mouseDown(with: mouse(.leftMouseDown, view, slider, at: 0.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, slider, at: 0.5))
        XCTAssertEqual(events.map { $0.0 }, ["update"])
        XCTAssertEqual(events.first?.1.first, .string("price"))
        XCTAssertEqual(events.first?.1.last?.asDouble ?? 0, 0.5, accuracy: 0.003)
        events = []
        let pill = try XCTUnwrap(element(view) { $0.kind == .button })
        view.mouseDown(with: mouse(.leftMouseDown, view, pill, at: 0.5))
        view.mouseUp(with: mouse(.leftMouseUp, view, pill, at: 0.5))
        XCTAssertEqual(events.map { $0.0 }, ["edit"])
    }

    func testRowReadsAsOneSliderWithLegacyActions() throws {
        let view = try makeView("Screen { Card { PreciseSliderRow(value: 0.25, id: \"price\", markers: [\"1\", \"100\"], showValue: \"25 Stars\", editable: true) } }")
        var events: [(String, [Value])] = []
        view.onEmit = { events.append(($0, $1)) }
        let children = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        XCTAssertEqual(children.count, 1, children.map { $0.accessibilityLabel() ?? "" }.joined(separator: ", "))
        let ax = try XCTUnwrap(children.first)
        XCTAssertEqual(ax.accessibilityRole(), .slider)
        XCTAssertEqual(ax.accessibilityLabel(), "1 – 100")
        XCTAssertEqual(ax.accessibilityValue() as? String, "25 Stars")
        XCTAssertTrue(ax.accessibilityPerformIncrement())
        XCTAssertEqual(events.last?.0, "update")
        XCTAssertEqual(events.last?.1.last?.asDouble ?? 0, 0.35, accuracy: 0.0001)
        let actions = try XCTUnwrap(ax.accessibilityCustomActions())
        XCTAssertEqual(actions.map { $0.name }, ["Up", "Down", "VoiceOver.Common.SetPrice"])
        events = []
        XCTAssertTrue(actions[1].handler?() ?? false)
        XCTAssertEqual(events.last?.1.last?.asDouble ?? 0, 0.15, accuracy: 0.0001)
        XCTAssertTrue(actions[2].handler?() ?? false)
        XCTAssertEqual(events.last?.0, "edit")
        events = []
        XCTAssertTrue(ax.accessibilityPerformPress())
        XCTAssertEqual(events.last?.0, "edit")
    }

    func testPlainRowHasNoSetPriceAndReadsAPercentage() throws {
        let view = try makeView("Screen { Card { PreciseSliderRow(value: 0.4, id: \"c\") } }")
        let ax = try XCTUnwrap((view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.first)
        XCTAssertEqual(ax.accessibilityValue() as? String, "40%")
        XCTAssertEqual(ax.accessibilityCustomActions()?.map { $0.name }, ["Up", "Down"])
    }

    func testKnobBitmapsAreBounded() throws {
        let view = try makeView("state ink = \"#000000\"\nVStack { Slider(0.5, lineWidth: 3).borderColor(ink).foreground(\"#ffffff\").frame(height: 20).fillWidth().id(\"slider\") }")
        _ = try XCTUnwrap(view as? LoomMacPageView).prepareScale(.init(percent: 100, backing: 2))
        func image(_ i: Int) throws -> AnyObject {
            view.setAndUpdate("ink", .string(String(format: "#%06x", UInt32(i))))
            return try XCTUnwrap(sliderPaint(view).knob.contents) as AnyObject
        }
        let images = try (0..<100).map(image)
        XCTAssertEqual(Set(images.map(ObjectIdentifier.init)).count, 100)
        let reused = try images.indices.reversed().filter { try image($0) === images[$0] }
        XCTAssertGreaterThan(reused.count, 1)
        XCTAssertLessThanOrEqual(reused.count, 32)
    }

    func testPooledLayersTakeTheNewBackingScale() throws {
        let view = try makeView("VStack { Text(\"a\").id(\"caption\"); Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth().id(\"slider\") }")
        _ = try XCTUnwrap(view as? LoomMacPageView).prepareScale(.init(percent: 100, backing: 2))
        XCTAssertEqual(try sliderPaint(view).knob.contentsScale, 2)
        _ = try XCTUnwrap(view as? LoomMacPageView).prepareScale(.init(percent: 100, backing: 1))
        for id in ["caption", "slider"] {
            let layers = paintLayers(view, id)
            XCTAssertFalse(layers.isEmpty)
            for layer in layers { XCTAssertEqual(layer.contentsScale, 1, id) }
        }
    }

    func testRowAndItsAccessibilityActionsAreFreedWithTheView() throws {
        weak var weakView: (any LoomPageView)?
        var actions: [NSAccessibilityCustomAction] = []
        try autoreleasepool {
            let view = try testView("Screen { Card { PreciseSliderRow(value: 0.25, id: \"p\", markers: [\"1\", \"9\"], showValue: \"25\", editable: true) } }", 400, 200)
            let window = makeTestWindow(showing: view)
            view.updateNow()
            let ax = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.first
            actions = ax?.accessibilityCustomActions() ?? []
            weakView = view
            closeTestWindow(window, detach: true)
        }
        let deadline = Date().addingTimeInterval(5)
        while weakView != nil && Date() < deadline {
            autoreleasepool { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        XCTAssertEqual(actions.count, 3)
        XCTAssertNil(weakView, "a held accessibility action keeps the view alive")
        XCTAssertFalse(actions[0].handler?() ?? true, "actions of a freed view do nothing")
    }
}
