import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PreciseSliderTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func makeView(_ source: String, width: CGFloat = 401, height: CGFloat = 300) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: width, height: height))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func element(_ view: LoomView, _ match: (Element) -> Bool) -> Element? {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, match($0) { found = $0 } }
        return found
    }

    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, at fraction: CGFloat) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + r.width * fraction, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func floorPixels(_ v: CGFloat, _ scale: CGFloat) -> CGFloat { floor(v * scale) / scale }

    func testLinearSliderLaysOutLikeLinearProgressControl() throws {
        let view = try makeView("VStack { Slider(0.37, lineWidth: 3).frame(height: 20).fillWidth() }.padding(h: 20)")
        for scale in [2.0, 1.0] as [CGFloat] {
            view.renderer.scale = scale
            view.forceFullRender()
            let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
            let layer = try XCTUnwrap(slider.renderObject as? BarLayer)
            XCTAssertEqual(layer.contentsScale, scale)
            let w = layer.bounds.width
            XCTAssertEqual(w, 361)
            let fill = floorPixels(w * 0.37, scale)
            XCTAssertEqual(layer.track.frame, CGRect(x: 0, y: floorPixels(8.5, scale), width: w, height: 3))
            XCTAssertEqual(layer.fill.frame, CGRect(x: 0, y: 0, width: fill, height: 3))
            XCTAssertTrue(layer.fill.superlayer === layer.track, "the track clips the fill, as LinearProgressControl's container View does")
            XCTAssertEqual(layer.track.cornerCurve, .continuous)
            XCTAssertEqual(layer.track.cornerRadius, 1.5)
            XCTAssertEqual(layer.fill.cornerCurve, .continuous)
            XCTAssertEqual(layer.knob.frame, CGRect(x: fill - 10, y: 0, width: 20, height: 20))
            XCTAssertNotNil(layer.knob.contents)
            XCTAssertEqual(layer.knob.shadowOpacity, 0)
            XCTAssertNil(layer.knob.backgroundColor)
        }
    }

    func testKnobStaysInsideTheTrackAtTheEnds() throws {
        for (value, x) in [(0.0, 0.0), (0.01, 0.0), (1.0, 341.0)] as [(Double, CGFloat)] {
            let view = try makeView("VStack { Slider(\(value), lineWidth: 3).frame(height: 20).fillWidth() }.padding(h: 20)")
            let layer = try XCTUnwrap(element(view) { $0.kind == .slider }?.renderObject as? BarLayer)
            XCTAssertEqual(layer.knob.frame.minX, x, "value \(value)")
        }
    }

    func testDefaultSliderLooksAsBefore() throws {
        let view = try makeView("state v = 0.5\nVStack { Slider(value: $v).fillWidth() }")
        let layer = try XCTUnwrap(element(view) { $0.kind == .slider }?.renderObject as? BarLayer)
        XCTAssertEqual(layer.track.frame.height, 4)
        XCTAssertNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertEqual(layer.knob.frame.width, layer.bounds.height)
    }

    func testPooledLinearLayerComesBackAsADefaultSlider() throws {
        let view = try makeView("state linear = true\nstate v = 0.5\nVStack { if linear { Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth() } else { Slider(value: $v).fillWidth() } }")
        view.runtime.set("linear", .bool(false))
        view.updateNow()
        let layer = try XCTUnwrap(element(view) { $0.kind == .slider }?.renderObject as? BarLayer)
        XCTAssertNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertNotNil(layer.knob.backgroundColor)
        XCTAssertEqual(layer.track.frame.height, 4)
    }

    func testClickChangesNothingUntilTheMouseMovesAndReleaseCommits() throws {
        let view = try makeView("state got = []\nVStack { Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth().onChange { got.append(newValue) } }.padding(h: 20)")
        let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
        func got() -> [Double] { (view.runtime.value(of: "got")?.asList ?? []).compactMap { $0.asDouble } }
        view.mouseDown(with: mouse(.leftMouseDown, view, slider, at: 0.1))
        view.updateNow()
        XCTAssertEqual(got(), [], "mouse-down alone changes nothing, like LinearProgressControl with liveScrobbling")
        view.mouseDragged(with: mouse(.leftMouseDragged, view, slider, at: 0.3))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, slider, at: 1.4))
        view.mouseUp(with: mouse(.leftMouseUp, view, slider, at: 0.6))
        view.updateNow()
        let values = got()
        XCTAssertEqual(values.count, 3)
        XCTAssertEqual(values[0], Double(Float(0.3)), accuracy: 0.003)
        XCTAssertEqual(values[1], 1)
        XCTAssertEqual(values[2], Double(Float(0.6)), accuracy: 0.003)
        XCTAssertEqual(values[0], Double(Float(values[0])), "values carry LinearProgressControl's Float precision")
    }

    func testBoundSliderStillMovesOnMouseDown() throws {
        let view = try makeView("state v = 0.0\nVStack { Slider(value: $v).frame(height: 22).fillWidth() }")
        let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
        view.mouseDown(with: mouse(.leftMouseDown, view, slider, at: 0.25))
        view.mouseUp(with: mouse(.leftMouseUp, view, slider, at: 0.25))
        XCTAssertEqual(view.runtime.value(of: "v")?.asDouble ?? 0, 0.25, accuracy: 0.01)
    }

    private func row(_ args: String) throws -> (LoomView, [(String, [Value])]) {
        try (makeView("Screen { Card { PreciseSliderRow(\(args)) } }"), [])
    }

    func testRowHeightsFollowLegacy() throws {
        for (args, height) in [("value: 0.5, id: \"p\"", 40.0), ("value: 0.5, id: \"p\", markers: [\"1\", \"9\"]", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\"", 60.0), ("value: 0.5, id: \"p\", showValue: \"5\", editable: true", 68.0)] as [(String, CGFloat)] {
            let (view, _) = try row(args)
            let slider = try XCTUnwrap(element(view) { $0.kind == .slider })
            var box: Element? = slider.parent
            while let b = box, b.kind != .zstack { box = b.parent }
            XCTAssertEqual(box?.frame.height, height, args)
            XCTAssertEqual(view.rect(of: slider).maxY - (box.map { view.rect(of: $0).minY } ?? 0), height == 40 ? 30 : height - 10, args)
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

    func testKnobBitmapsAreBounded() {
        for i in 0..<100 {
            _ = BarLayer.knobImage(20, scale: 2, ring: LoomTheme.rgb(UInt32(i)), disc: LoomTheme.rgb(0xffffff))
        }
        XCTAssertLessThanOrEqual(BarLayer.knobs.count, 32)
    }

    func testPooledLayersTakeTheNewBackingScale() throws {
        let view = try makeView("VStack { Text(\"a\"); Slider(0.5, lineWidth: 3).frame(height: 20).fillWidth() }")
        view.renderer.scale = 1
        view.forceFullRender()
        view.runtime.root.forEachDescendant { e in
            if let l = e.renderObject as? CALayer { XCTAssertEqual(l.contentsScale, 1, "\(e.kind)") }
        }
    }
    func testRowAndItsAccessibilityActionsAreFreedWithTheView() throws {
        weak var weakView: LoomView?
        var actions: [NSAccessibilityCustomAction] = []
        try autoreleasepool {
            let doc = try LoomCompiler.compile("Screen { Card { PreciseSliderRow(value: 0.25, id: \"p\", markers: [\"1\", \"9\"], showValue: \"25\", editable: true) } }", prelude: LoomPrelude.telegram)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 400, height: 200))
            window.contentView = view
            view.updateNow()
            let ax = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.first
            actions = ax?.accessibilityCustomActions() ?? []
            weakView = view
            window.contentView = nil
            window.close()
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
