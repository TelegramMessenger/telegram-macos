import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class SliderKnobTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private static let bipolar = """
    state v = 50
    state phases = ""
    state changes = 0
    ZStack(alignment: .topLeading) { Slider(v, min: -100, max: 100, knob: 17, origin: 0).tint("#0000ff").background("#00ff00").onChange { v = round(newValue); changes = changes + 1 }.onScrub { if phase != "hover" { phases = phases + phase + "," } }.frame(width: 217, height: 26) }.frame(width: 240, height: 40)
    """

    private func makeView(_ source: String) throws -> LoomView {
        let doc = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: NSRect(x: 0, y: 0, width: 240, height: 40))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func slider(_ view: LoomView) throws -> (Element, BarLayer) {
        var found: Element?
        view.runtime.root.forEachDescendant { if found == nil, $0.kind == .slider { found = $0 } }
        let e = try XCTUnwrap(found)
        return (e, try XCTUnwrap(e.renderObject as? BarLayer))
    }

    private func mouse(_ type: NSEvent.EventType, _ view: LoomView, _ e: Element, x: CGFloat, clicks: Int = 1) -> NSEvent {
        let r = view.rect(of: e)
        let p = view.convert(NSPoint(x: r.minX + x, y: r.midY), to: nil)
        return NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func number(_ view: LoomView, _ name: String) -> Double { view.runtime.value(of: name)?.asDouble ?? -999 }

    func testLaysOutLikeEditVideoSliderView() throws {
        let view = try makeView(Self.bipolar)
        let (_, layer) = try slider(view)
        XCTAssertEqual(layer.track.frame, CGRect(x: 8.5, y: 12, width: 200, height: 2))
        XCTAssertEqual(layer.fill.frame, CGRect(x: 108.5, y: 12, width: 50, height: 2), "the fill runs from the origin to the value")
        XCTAssertEqual(layer.knob.frame.origin, CGPoint(x: 150 - BarLayer.knobPad, y: 4 - BarLayer.knobPad), "the knob image carries its shadow in a 3 pt pad")
        XCTAssertEqual(layer.knob.frame.height, 17 + BarLayer.knobPad * 2)
        XCTAssertNotNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.shadowOpacity, 0)
        XCTAssertEqual(layer.fill.backgroundColor, LoomTheme.rgb(0x0000ff))
        XCTAssertEqual(layer.track.backgroundColor, LoomTheme.rgb(0x00ff00))
        let tick = try XCTUnwrap(layer.sublayers?.first { $0 !== layer.track && $0 !== layer.fill && $0 !== layer.knob })
        XCTAssertEqual(tick.frame, CGRect(x: 106.5, y: 7, width: 4, height: 12))
        XCTAssertEqual(tick.backgroundColor, LoomTheme.rgb(0x0000ff))

        view.runtime.set("v", .double(-100))
        view.updateNow()
        XCTAssertEqual(layer.fill.frame, CGRect(x: 8.5, y: 12, width: 100, height: 2), "a negative value fills from the value to the origin")
        XCTAssertEqual(layer.knob.frame.minX, -BarLayer.knobPad)
    }

    func testWithoutOriginFillsFromMinimumWithoutTick() throws {
        let view = try makeView("state v = 25\nZStack(alignment: .topLeading) { Slider(v, min: 0, max: 100, knob: 17).frame(width: 117, height: 26) }")
        let (_, layer) = try slider(view)
        XCTAssertEqual(layer.fill.frame, CGRect(x: 8.5, y: 12, width: 25, height: 2))
        XCTAssertEqual(layer.sublayers?.count, 3)
    }

    func testPressDragReleaseAndDoubleClick() throws {
        let view = try makeView(Self.bipolar)
        let (e, _) = try slider(view)
        view.mouseDown(with: mouse(.leftMouseDown, view, e, x: 8.5))
        view.updateNow()
        XCTAssertEqual(number(view, "v"), -100, "a press moves the knob at once, mapped across the inset track")
        XCTAssertEqual(view.runtime.value(of: "phases"), .string("start,"))
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, x: 158.5))
        view.updateNow()
        XCTAssertEqual(number(view, "v"), 50)
        view.mouseDragged(with: mouse(.leftMouseDragged, view, e, x: 400))
        view.updateNow()
        XCTAssertEqual(number(view, "v"), 100, "clamped to max")
        view.mouseUp(with: mouse(.leftMouseUp, view, e, x: 400))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "phases"), .string("start,end,"), "end comes after the release's change")
        XCTAssertEqual(number(view, "changes"), 4)

        view.mouseDown(with: mouse(.leftMouseDown, view, e, x: 30, clicks: 2))
        view.mouseUp(with: mouse(.leftMouseUp, view, e, x: 30, clicks: 2))
        view.updateNow()
        XCTAssertEqual(number(view, "v"), 0, "a double click returns to the origin")
        XCTAssertEqual(view.runtime.value(of: "phases"), .string("start,end,"), "a double click is no drag")
        XCTAssertEqual(number(view, "changes"), 5)
    }

    func testPlainSliderKeepsItsLookAfterLeavingKnobMode() throws {
        let view = try makeView("state k = 17\nZStack(alignment: .topLeading) { Slider(0.5, knob: k, origin: 0.5).frame(width: 117, height: 22) }")
        let (_, layer) = try slider(view)
        XCTAssertEqual(layer.sublayers?.count, 4)
        view.runtime.set("k", .null)
        view.updateNow()
        XCTAssertEqual(layer.sublayers?.count, 3)
        XCTAssertEqual(layer.track.frame.height, 4)
        XCTAssertEqual(layer.knob.frame.width, 22)
        XCTAssertEqual(layer.knob.shadowRadius, 2)
        XCTAssertEqual(layer.knob.shadowOpacity, 0.25)
        XCTAssertNil(layer.knob.contents)
        XCTAssertEqual(layer.knob.cornerRadius, 11)
    }
}
